import 'package:flutter/material.dart';

import 'mode_tokens.dart';

@immutable
class TransumThemeExt extends ThemeExtension<TransumThemeExt> {
  const TransumThemeExt({
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceMuted,
    required this.surfacePressed,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.border,
    required this.borderSubtle,
    required this.primarySoft,
    required this.onPrimarySoft,
    required this.accent,
    required this.onAccent,
    required this.success,
    required this.onSuccess,
    required this.successSoft,
    required this.onSuccessSoft,
    required this.warning,
    required this.onWarning,
    required this.warningSoft,
    required this.onWarningSoft,
    required this.danger,
    required this.onDanger,
    required this.dangerSoft,
    required this.onDangerSoft,
    required this.scrim,
    required this.sheetHandle,
    required this.mapUserDot,
    required this.mapUserHalo,
    required this.mapWalkRoute,
  });

  final Color background;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceMuted;
  final Color surfacePressed;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color border;
  final Color borderSubtle;
  final Color primarySoft;
  final Color onPrimarySoft;
  final Color accent;
  final Color onAccent;
  final Color success;
  final Color onSuccess;
  final Color successSoft;
  final Color onSuccessSoft;
  final Color warning;
  final Color onWarning;
  final Color warningSoft;
  final Color onWarningSoft;
  final Color danger;
  final Color onDanger;
  final Color dangerSoft;
  final Color onDangerSoft;
  final Color scrim;
  final Color sheetHandle;
  final Color mapUserDot;
  final Color mapUserHalo;
  final Color mapWalkRoute;

  static const TransumThemeExt light = TransumThemeExt(
    background: Color(0xFFF8FAFC),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFEFF4FB),
    surfacePressed: Color(0xFFE2EAF6),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    textMuted: Color(0xFF475569),
    border: Color(0xFFCBD5E1),
    borderSubtle: Color(0xFFE2E8F0),
    primarySoft: Color(0xFFDBEAFE),
    onPrimarySoft: Color(0xFF1E3A8A),
    accent: Color(0xFFC2410C),
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF15803D),
    onSuccess: Color(0xFFFFFFFF),
    successSoft: Color(0xFFDCFCE7),
    onSuccessSoft: Color(0xFF14532D),
    warning: Color(0xFFB45309),
    onWarning: Color(0xFFFFFFFF),
    warningSoft: Color(0xFFFEF3C7),
    onWarningSoft: Color(0xFF78350F),
    danger: Color(0xFFB91C1C),
    onDanger: Color(0xFFFFFFFF),
    dangerSoft: Color(0xFFFEE2E2),
    onDangerSoft: Color(0xFF7F1D1D),
    scrim: Color(0x8F0F172A),
    sheetHandle: Color(0xFF94A3B8),
    mapUserDot: Color(0xFF2563EB),
    mapUserHalo: Color(0x382563EB),
    mapWalkRoute: Color(0xFF334155),
  );

  static const TransumThemeExt dark = TransumThemeExt(
    background: Color(0xFF0B1120),
    surface: Color(0xFF111827),
    surfaceElevated: Color(0xFF1E293B),
    surfaceMuted: Color(0xFF1E293B),
    surfacePressed: Color(0xFF293548),
    textPrimary: Color(0xFFF8FAFC),
    textSecondary: Color(0xFFCBD5E1),
    textMuted: Color(0xFFA3B3C6),
    border: Color(0xFF334155),
    borderSubtle: Color(0xFF1F2937),
    primarySoft: Color(0xFF1E3A5F),
    onPrimarySoft: Color(0xFFDBEAFE),
    accent: Color(0xFFFB923C),
    onAccent: Color(0xFF0B1120),
    success: Color(0xFF4ADE80),
    onSuccess: Color(0xFF052E16),
    successSoft: Color(0xFF14532D),
    onSuccessSoft: Color(0xFFDCFCE7),
    warning: Color(0xFFFBBF24),
    onWarning: Color(0xFF0B1120),
    warningSoft: Color(0xFF451A03),
    onWarningSoft: Color(0xFFFDE68A),
    danger: Color(0xFFF87171),
    onDanger: Color(0xFF0B1120),
    dangerSoft: Color(0xFF450A0A),
    onDangerSoft: Color(0xFFFECACA),
    scrim: Color(0xBD020617),
    sheetHandle: Color(0xFF475569),
    mapUserDot: Color(0xFF60A5FA),
    mapUserHalo: Color(0x4760A5FA),
    mapWalkRoute: Color(0xFFCBD5E1),
  );

  @override
  TransumThemeExt copyWith({
    Color? background,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceMuted,
    Color? surfacePressed,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? border,
    Color? borderSubtle,
    Color? primarySoft,
    Color? onPrimarySoft,
    Color? accent,
    Color? onAccent,
    Color? success,
    Color? onSuccess,
    Color? successSoft,
    Color? onSuccessSoft,
    Color? warning,
    Color? onWarning,
    Color? warningSoft,
    Color? onWarningSoft,
    Color? danger,
    Color? onDanger,
    Color? dangerSoft,
    Color? onDangerSoft,
    Color? scrim,
    Color? sheetHandle,
    Color? mapUserDot,
    Color? mapUserHalo,
    Color? mapWalkRoute,
  }) =>
      TransumThemeExt(
        background: background ?? this.background,
        surface: surface ?? this.surface,
        surfaceElevated: surfaceElevated ?? this.surfaceElevated,
        surfaceMuted: surfaceMuted ?? this.surfaceMuted,
        surfacePressed: surfacePressed ?? this.surfacePressed,
        textPrimary: textPrimary ?? this.textPrimary,
        textSecondary: textSecondary ?? this.textSecondary,
        textMuted: textMuted ?? this.textMuted,
        border: border ?? this.border,
        borderSubtle: borderSubtle ?? this.borderSubtle,
        primarySoft: primarySoft ?? this.primarySoft,
        onPrimarySoft: onPrimarySoft ?? this.onPrimarySoft,
        accent: accent ?? this.accent,
        onAccent: onAccent ?? this.onAccent,
        success: success ?? this.success,
        onSuccess: onSuccess ?? this.onSuccess,
        successSoft: successSoft ?? this.successSoft,
        onSuccessSoft: onSuccessSoft ?? this.onSuccessSoft,
        warning: warning ?? this.warning,
        onWarning: onWarning ?? this.onWarning,
        warningSoft: warningSoft ?? this.warningSoft,
        onWarningSoft: onWarningSoft ?? this.onWarningSoft,
        danger: danger ?? this.danger,
        onDanger: onDanger ?? this.onDanger,
        dangerSoft: dangerSoft ?? this.dangerSoft,
        onDangerSoft: onDangerSoft ?? this.onDangerSoft,
        scrim: scrim ?? this.scrim,
        sheetHandle: sheetHandle ?? this.sheetHandle,
        mapUserDot: mapUserDot ?? this.mapUserDot,
        mapUserHalo: mapUserHalo ?? this.mapUserHalo,
        mapWalkRoute: mapWalkRoute ?? this.mapWalkRoute,
      );

  @override
  TransumThemeExt lerp(covariant ThemeExtension<TransumThemeExt>? other, double t) {
    if (other is! TransumThemeExt) return this;
    return TransumThemeExt(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      surfacePressed: Color.lerp(surfacePressed, other.surfacePressed, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      primarySoft: Color.lerp(primarySoft, other.primarySoft, t)!,
      onPrimarySoft: Color.lerp(onPrimarySoft, other.onPrimarySoft, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      success: Color.lerp(success, other.success, t)!,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      onSuccessSoft: Color.lerp(onSuccessSoft, other.onSuccessSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      onWarningSoft: Color.lerp(onWarningSoft, other.onWarningSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      onDangerSoft: Color.lerp(onDangerSoft, other.onDangerSoft, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      sheetHandle: Color.lerp(sheetHandle, other.sheetHandle, t)!,
      mapUserDot: Color.lerp(mapUserDot, other.mapUserDot, t)!,
      mapUserHalo: Color.lerp(mapUserHalo, other.mapUserHalo, t)!,
      mapWalkRoute: Color.lerp(mapWalkRoute, other.mapWalkRoute, t)!,
    );
  }
}

extension TransumThemeBuildContext on BuildContext {
  TransumThemeExt get transumTheme {
    final ext = Theme.of(this).extension<TransumThemeExt>();
    return ext ??
        (Theme.of(this).brightness == Brightness.dark
            ? TransumThemeExt.dark
            : TransumThemeExt.light);
  }
}

ThemeData buildLightTheme() => _buildTheme(
      brightness: Brightness.light,
      primary: const Color(0xFF2563EB),
      onPrimary: const Color(0xFFFFFFFF),
      ext: TransumThemeExt.light,
    );

ThemeData buildDarkTheme() => _buildTheme(
      brightness: Brightness.dark,
      primary: const Color(0xFF60A5FA),
      onPrimary: const Color(0xFF0B1120),
      ext: TransumThemeExt.dark,
    );

ThemeData _buildTheme({
  required Brightness brightness,
  required Color primary,
  required Color onPrimary,
  required TransumThemeExt ext,
}) {
  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: ext.primarySoft,
    onPrimaryContainer: ext.onPrimarySoft,
    secondary: ext.accent,
    onSecondary: ext.onAccent,
    error: ext.danger,
    onError: ext.onDanger,
    errorContainer: ext.dangerSoft,
    onErrorContainer: ext.onDangerSoft,
    surface: ext.surface,
    onSurface: ext.textPrimary,
    onSurfaceVariant: ext.textSecondary,
    outline: ext.border,
    outlineVariant: ext.borderSubtle,
  );

  final textTheme = TextTheme(
    headlineSmall: TextStyle(
      fontSize: 24,
      height: 1.25,
      fontWeight: FontWeight.w700,
      color: ext.textPrimary,
    ),
    titleLarge: TextStyle(
      fontSize: 18,
      height: 1.33,
      fontWeight: FontWeight.w700,
      color: ext.textPrimary,
    ),
    titleMedium: TextStyle(
      fontSize: 16,
      height: 1.37,
      fontWeight: FontWeight.w600,
      color: ext.textPrimary,
    ),
    bodyMedium: TextStyle(
      fontSize: 14,
      height: 1.43,
      fontWeight: FontWeight.w400,
      color: ext.textPrimary,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      height: 1.33,
      fontWeight: FontWeight.w500,
      color: ext.textSecondary,
    ),
    labelMedium: TextStyle(
      fontSize: 12,
      height: 1.33,
      fontWeight: FontWeight.w600,
      color: ext.textPrimary,
    ),
    labelSmall: TextStyle(
      fontSize: 11,
      height: 1.27,
      fontWeight: FontWeight.w600,
      color: ext.textMuted,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: ext.background,
    textTheme: textTheme,
    extensions: <ThemeExtension<dynamic>>[ext],
    appBarTheme: AppBarTheme(
      backgroundColor: ext.surface,
      foregroundColor: ext.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 1,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: ext.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TransumRadius.md),
        side: BorderSide(color: ext.borderSubtle),
      ),
      margin: EdgeInsets.zero,
    ),
    dividerTheme: DividerThemeData(
      color: ext.borderSubtle,
      thickness: 1,
      space: 1,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ext.surfaceMuted,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: TransumSpacing.md,
        vertical: TransumSpacing.md,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(TransumRadius.md),
        borderSide: BorderSide(color: ext.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(TransumRadius.md),
        borderSide: BorderSide(color: ext.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(TransumRadius.md),
        borderSide: BorderSide(color: primary, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(TransumTouchTarget.minSize, TransumTouchTarget.minSize),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TransumRadius.md),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(TransumTouchTarget.minSize, TransumTouchTarget.minSize),
        side: BorderSide(color: ext.border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TransumRadius.md),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: ext.surface,
      selectedColor: ext.primarySoft,
      side: BorderSide(color: ext.border),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TransumRadius.pill),
      ),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: ext.textPrimary,
      ),
    ),
  );
}
