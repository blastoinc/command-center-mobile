import 'package:flutter/material.dart';

/// Locked Blasto Inc product UI: 06 Iridescent Horizon and 03 Dusk Atelier.
class BlastoColors {
  final Color canvas;
  final Color sunken;
  final Color surface;
  final Color raised;
  final Color alt;
  final Color ink;
  final Color muted;
  final Color line;
  final Color lineStrong;
  final Color accent;
  final Color accentPressed;
  final Color accentSoft;
  final Color onAccent;
  final Color danger;
  final Color dangerText;
  final Color dangerBg;
  final List<Color> brandGradient;
  final StatusPalette success;
  final StatusPalette warning;
  final StatusPalette dangerStatus;
  final StatusPalette info;
  final StatusPalette queued;
  final StatusPalette neutral;

  const BlastoColors({
    required this.canvas,
    required this.sunken,
    required this.surface,
    required this.raised,
    required this.alt,
    required this.ink,
    required this.muted,
    required this.line,
    required this.lineStrong,
    required this.accent,
    required this.accentPressed,
    required this.accentSoft,
    required this.onAccent,
    required this.danger,
    required this.dangerText,
    required this.dangerBg,
    required this.brandGradient,
    required this.success,
    required this.warning,
    required this.dangerStatus,
    required this.info,
    required this.queued,
    required this.neutral,
  });

  static const light = BlastoColors(
    canvas: Color(0xFFF8F7FC),
    sunken: Color(0xFFF0EEF9),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    alt: Color(0xFFF6F5FC),
    ink: Color(0xFF161529),
    muted: Color(0xFF5B587A),
    line: Color(0xFFE3E0F2),
    lineStrong: Color(0xFFCDC8E8),
    accent: Color(0xFF7C3AED),
    accentPressed: Color(0xFF6C23EB),
    accentSoft: Color(0xFFF3ECFF),
    onAccent: Color(0xFFFFFFFF),
    danger: Color(0xFFE11D48),
    dangerText: Color(0xFFD11B43),
    dangerBg: Color(0xFFFFEBEF),
    brandGradient: [Color(0xFFF97352), Color(0xFF8B5CF6), Color(0xFF38BDF8)],
    success: StatusPalette(Color(0xFF0D9488), Color(0xFFE6FAF8), Color(0xFF0B7D72)),
    warning: StatusPalette(Color(0xFFEA580C), Color(0xFFFFF1E8), Color(0xFFBE480A)),
    dangerStatus: StatusPalette(Color(0xFFE11D48), Color(0xFFFFEBEF), Color(0xFFD11B43)),
    info: StatusPalette(Color(0xFF38BDF8), Color(0xFFEBF9FF), Color(0xFF0676A8)),
    queued: StatusPalette(Color(0xFF8B5CF6), Color(0xFFF3EDFF), Color(0xFF7A44F5)),
    neutral: StatusPalette(Color(0xFF8B88A6), Color(0xFFEBEAF2), Color(0xFF5B587A)),
  );

  static const dark = BlastoColors(
    canvas: Color(0xFF141318),
    sunken: Color(0xFF1B1A22),
    surface: Color(0xFF1E1D24),
    raised: Color(0xFF262530),
    alt: Color(0xFF262530),
    ink: Color(0xFFF6F5FA),
    muted: Color(0xFFA4A1B5),
    line: Color(0xFF2E2C3A),
    lineStrong: Color(0xFF3F3C50),
    accent: Color(0xFFFF785A),
    accentPressed: Color(0xFFFF896E),
    accentSoft: Color(0x29FF785A),
    onAccent: Color(0xFF141318),
    danger: Color(0xFFFB7185),
    dangerText: Color(0xFFFB7185),
    dangerBg: Color(0x29FB7185),
    brandGradient: [Color(0xFFFF785A), Color(0xFFFF946E)],
    success: StatusPalette(Color(0xFF34D399), Color(0x2634D399), Color(0xFF34D399)),
    warning: StatusPalette(Color(0xFFFBBF24), Color(0x26FBBF24), Color(0xFFFBBF24)),
    dangerStatus: StatusPalette(Color(0xFFFB7185), Color(0x29FB7185), Color(0xFFFB7185)),
    info: StatusPalette(Color(0xFF60A5FA), Color(0x2960A5FA), Color(0xFF60A5FA)),
    queued: StatusPalette(Color(0xFFC084FC), Color(0x29C084FC), Color(0xFFC084FC)),
    neutral: StatusPalette(Color(0xFFA4A1B5), Color(0xFF33323B), Color(0xFFC9C6D8)),
  );

  static BlastoColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  StatusPalette status(String key) => switch (key) {
        'success' || 'healthy' || 'active' || 'compliant' || 'allowed' || 'allow' || 'closed' => success,
        'warning' || 'warn' || 'paused' || 'parked' || 'soft_drift' || 'advisory' => warning,
        'danger' || 'error' || 'critical' || 'blocked' || 'hard_drift' || 'denied' || 'deny' ||
        'open' || 'frozen' =>
          dangerStatus,
        'queued' || 'needs_approval' || 'draft' || 'idle' => queued,
        'info' || 'inspect' || 'direct' || 'redirect' => info,
        _ => info,
      };
}

class StatusPalette {
  final Color base;
  final Color background;
  final Color text;
  const StatusPalette(this.base, this.background, this.text);
}

class BlastoRadii {
  static const button = 11.0;
  static const input = 10.0;
  static const card = 16.0;
  static const sheet = 20.0;
  static const pill = 999.0;
  static const touch = 44.0;
}

ThemeData blastoTheme(Brightness brightness) {
  final colors = brightness == Brightness.dark ? BlastoColors.dark : BlastoColors.light;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: colors.accent,
    onPrimary: colors.onAccent,
    primaryContainer: colors.accentSoft,
    onPrimaryContainer: colors.ink,
    secondary: colors.accent,
    onSecondary: colors.onAccent,
    secondaryContainer: colors.accentSoft,
    onSecondaryContainer: colors.ink,
    tertiary: colors.info.base,
    onTertiary: colors.onAccent,
    error: colors.danger,
    onError: colors.onAccent,
    errorContainer: colors.dangerBg,
    onErrorContainer: colors.dangerText,
    surface: colors.surface,
    onSurface: colors.ink,
    onSurfaceVariant: colors.muted,
    outline: colors.lineStrong,
    outlineVariant: colors.line,
    surfaceContainerLowest: colors.canvas,
    surfaceContainerLow: colors.sunken,
    surfaceContainer: colors.alt,
    surfaceContainerHigh: colors.raised,
    surfaceContainerHighest: colors.raised,
    inverseSurface: colors.ink,
    onInverseSurface: colors.canvas,
    inversePrimary: colors.accentPressed,
    shadow: colors.ink.withValues(alpha: 0.16),
    scrim: colors.ink.withValues(alpha: 0.40),
  );
  final radius = BorderRadius.circular(BlastoRadii.button);
  final inputRadius = BorderRadius.circular(BlastoRadii.input);
  final cardRadius = BorderRadius.circular(BlastoRadii.card);
  final sheetRadius = BorderRadius.circular(BlastoRadii.sheet);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: colors.canvas,
    canvasColor: colors.canvas,
    cardColor: colors.surface,
    dividerColor: colors.line,
    disabledColor: colors.muted,
    splashColor: colors.accentSoft,
    highlightColor: colors.accentSoft,
    focusColor: colors.accentSoft,
    hoverColor: colors.alt,
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      foregroundColor: colors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: colors.ink,
      ),
      iconTheme: IconThemeData(color: colors.ink, size: 22),
    ),
    cardTheme: CardThemeData(
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: cardRadius,
        side: BorderSide(color: colors.line),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: sheetRadius),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.raised,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: colors.raised,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(BlastoRadii.sheet)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: colors.raised,
      contentTextStyle: TextStyle(fontFamily: 'Inter', color: colors.ink),
      actionTextColor: colors.accent,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(BlastoRadii.card)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surface,
      hintStyle: TextStyle(color: colors.muted),
      labelStyle: TextStyle(color: colors.muted),
      border: OutlineInputBorder(borderRadius: inputRadius, borderSide: BorderSide(color: colors.lineStrong)),
      enabledBorder: OutlineInputBorder(borderRadius: inputRadius, borderSide: BorderSide(color: colors.lineStrong)),
      focusedBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: colors.accent, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(BlastoRadii.touch, BlastoRadii.touch),
        backgroundColor: colors.accent,
        foregroundColor: colors.onAccent,
        disabledBackgroundColor: colors.sunken,
        disabledForegroundColor: colors.muted,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ).copyWith(
        overlayColor: WidgetStatePropertyAll(colors.accentPressed.withValues(alpha: 0.16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(BlastoRadii.touch, BlastoRadii.touch),
        foregroundColor: colors.ink,
        side: BorderSide(color: colors.lineStrong),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(BlastoRadii.touch, BlastoRadii.touch),
        foregroundColor: colors.accent,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(BlastoRadii.touch, BlastoRadii.touch),
        foregroundColor: colors.ink,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.alt,
      selectedColor: colors.accentSoft,
      disabledColor: colors.sunken,
      labelStyle: TextStyle(fontFamily: 'Inter', color: colors.ink),
      secondaryLabelStyle: TextStyle(fontFamily: 'Inter', color: colors.ink),
      side: BorderSide(color: colors.line),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: colors.muted,
      textColor: colors.ink,
      minVerticalPadding: 12,
      shape: RoundedRectangleBorder(borderRadius: cardRadius),
    ),
    dividerTheme: DividerThemeData(color: colors.line, space: 1, thickness: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: colors.accent),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.accent,
      foregroundColor: colors.onAccent,
    ),
    textTheme: TextTheme(
      titleLarge: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: colors.ink),
      titleMedium: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: colors.ink),
      bodyLarge: TextStyle(fontFamily: 'Inter', color: colors.ink),
      bodyMedium: TextStyle(fontFamily: 'Inter', color: colors.ink),
      bodySmall: TextStyle(fontFamily: 'Inter', color: colors.muted),
      labelLarge: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, color: colors.ink),
    ),
  );
}

class StatusPill extends StatelessWidget {
  final String label;
  final String tone;
  const StatusPill(this.label, {this.tone = 'info', super.key});

  @override
  Widget build(BuildContext context) {
    final palette = BlastoColors.of(context).status(tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(BlastoRadii.pill),
      ),
      child: Text(label, style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: palette.text,
      )),
    );
  }
}

class BrandRule extends StatelessWidget {
  const BrandRule({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = BlastoColors.of(context);
    return Container(
      height: 4,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(BlastoRadii.pill),
        gradient: LinearGradient(colors: colors.brandGradient),
      ),
    );
  }
}
