import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// IRIS Link Studio Design System tokens:
/// Obsidian Graphite (dark) & Porcelain Alabaster (light) palettes,
/// crisp hairline borders, high-contrast ink hierarchy, and tuned motion.
class LivingFlowTokens extends ThemeExtension<LivingFlowTokens> {
  const LivingFlowTokens({
    required this.canvas,
    required this.sidebarSurface,
    required this.acrylicSurface,
    required this.acrylicElevated,
    required this.surfaceSunken,
    required this.hoverSurface,
    required this.surfaceActive,
    required this.acrylicBorder,
    required this.hoverBorder,
    required this.specularHighlight,
    required this.condensedLightGlow,
    required this.primaryAccent,
    required this.secondaryAqua,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.heroStart,
    required this.heroMid,
    required this.heroEnd,
    required this.success,
    required this.warning,
    required this.danger,
    required this.isDark,
  });

  final Color canvas;
  final Color sidebarSurface;
  final Color acrylicSurface;
  final Color acrylicElevated;
  final Color surfaceSunken;
  final Color hoverSurface;
  final Color surfaceActive;
  final Color acrylicBorder;
  final Color hoverBorder;
  final Color specularHighlight;
  final Color condensedLightGlow;
  final Color primaryAccent;
  final Color secondaryAqua;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;
  final Color heroStart;
  final Color heroMid;
  final Color heroEnd;
  final Color success;
  final Color warning;
  final Color danger;
  final bool isDark;

  static const double radiusSm = 10.0;
  static const double radiusMd = 14.0;
  static const double radiusLg = 20.0;
  static const double radiusXl = 24.0;
  static const double radiusPill = 999.0;

  static const double spaceXs = 4.0;
  static const double spaceSm = 8.0;
  static const double spaceMd = 12.0;
  static const double spaceLg = 16.0;
  static const double spaceXl = 24.0;
  static const double space2xl = 32.0;

  static const light = LivingFlowTokens(
    canvas: Color(0xFFF4F6F9),
    sidebarSurface: Color(0xFFFAFBFD),
    acrylicSurface: Color(0xFFFFFFFF),
    acrylicElevated: Color(0xFFFFFFFF),
    surfaceSunken: Color(0xFFEFF2F7),
    hoverSurface: Color(0xFFF2F5FA),
    surfaceActive: Color(0xFFE7F0FF),
    acrylicBorder: Color(0xFFE7EBF2),
    hoverBorder: Color(0xFFBDD3FC),
    specularHighlight: Color(0xFFFFFFFF),
    condensedLightGlow: Color(0x160A59F7),
    primaryAccent: Color(0xFF0A59F7),
    secondaryAqua: Color(0xFF00A6E0),
    inkPrimary: Color(0xFF101521),
    inkSecondary: Color(0xFF485164),
    inkMuted: Color(0xFF5F687B),
    heroStart: Color(0xFFFFFFFF),
    heroMid: Color(0xFFF7FAFF),
    heroEnd: Color(0xFFEBF4FF),
    success: Color(0xFF059669),
    warning: Color(0xFFD97706),
    danger: Color(0xFFDC2626),
    isDark: false,
  );

  static const dark = LivingFlowTokens(
    canvas: Color(0xFF0A0C10),
    sidebarSurface: Color(0xFF11141C),
    acrylicSurface: Color(0xFF161A24),
    acrylicElevated: Color(0xFF1D2230),
    surfaceSunken: Color(0xFF12151E),
    hoverSurface: Color(0xFF1E2432),
    surfaceActive: Color(0xFF162645),
    acrylicBorder: Color(0xFF222836),
    hoverBorder: Color(0xFF3A4966),
    specularHighlight: Color(0x1CFFFFFF),
    condensedLightGlow: Color(0x222F7BFF),
    primaryAccent: Color(0xFF2F7BFF),
    secondaryAqua: Color(0xFF32C5FF),
    inkPrimary: Color(0xFFF2F5FA),
    inkSecondary: Color(0xFFA3AEBF),
    inkMuted: Color(0xFF8390A6),
    heroStart: Color(0xFF161B26),
    heroMid: Color(0xFF151B28),
    heroEnd: Color(0xFF121C2E),
    success: Color(0xFF34D399),
    warning: Color(0xFFFBBF24),
    danger: Color(0xFFF87171),
    isDark: true,
  );

  static const SpringDescription fluidSpring = SpringDescription(
    mass: 1.0,
    stiffness: 400.0,
    damping: 32.0,
  );

  static const SpringDescription elasticRebound = SpringDescription(
    mass: 0.9,
    stiffness: 480.0,
    damping: 30.0,
  );

  static const Curve flowCurve = Curves.easeOutCubic;
  static const Duration fastDuration = Duration(milliseconds: 140);
  static const Duration mediumDuration = Duration(milliseconds: 220);

  String? get monoFont => !kIsWeb && Platform.isWindows ? 'Cascadia Mono' : null;
  List<String> get monoFallbacks => const [
        'Consolas',
        'JetBrains Mono',
        'Ubuntu Mono',
        'DejaVu Sans Mono',
        'monospace',
      ];

  TextStyle monoStyle({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
    double height = 1.3,
  }) {
    return TextStyle(
      fontFamily: monoFont,
      fontFamilyFallback: monoFallbacks,
      fontSize: fontSize,
      fontWeight: fontWeight,
      height: height,
      color: color ?? inkPrimary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static LivingFlowTokens of(BuildContext context) {
    return Theme.of(context).extension<LivingFlowTokens>() ?? dark;
  }

  @override
  LivingFlowTokens copyWith({
    Color? canvas,
    Color? sidebarSurface,
    Color? acrylicSurface,
    Color? acrylicElevated,
    Color? surfaceSunken,
    Color? hoverSurface,
    Color? surfaceActive,
    Color? acrylicBorder,
    Color? hoverBorder,
    Color? specularHighlight,
    Color? condensedLightGlow,
    Color? primaryAccent,
    Color? secondaryAqua,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkMuted,
    Color? heroStart,
    Color? heroMid,
    Color? heroEnd,
    Color? success,
    Color? warning,
    Color? danger,
    bool? isDark,
  }) {
    return LivingFlowTokens(
      canvas: canvas ?? this.canvas,
      sidebarSurface: sidebarSurface ?? this.sidebarSurface,
      acrylicSurface: acrylicSurface ?? this.acrylicSurface,
      acrylicElevated: acrylicElevated ?? this.acrylicElevated,
      surfaceSunken: surfaceSunken ?? this.surfaceSunken,
      hoverSurface: hoverSurface ?? this.hoverSurface,
      surfaceActive: surfaceActive ?? this.surfaceActive,
      acrylicBorder: acrylicBorder ?? this.acrylicBorder,
      hoverBorder: hoverBorder ?? this.hoverBorder,
      specularHighlight: specularHighlight ?? this.specularHighlight,
      condensedLightGlow: condensedLightGlow ?? this.condensedLightGlow,
      primaryAccent: primaryAccent ?? this.primaryAccent,
      secondaryAqua: secondaryAqua ?? this.secondaryAqua,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
      heroStart: heroStart ?? this.heroStart,
      heroMid: heroMid ?? this.heroMid,
      heroEnd: heroEnd ?? this.heroEnd,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      isDark: isDark ?? this.isDark,
    );
  }

  @override
  LivingFlowTokens lerp(ThemeExtension<LivingFlowTokens>? other, double t) {
    if (other is! LivingFlowTokens) return this;
    return LivingFlowTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      sidebarSurface: Color.lerp(sidebarSurface, other.sidebarSurface, t)!,
      acrylicSurface: Color.lerp(acrylicSurface, other.acrylicSurface, t)!,
      acrylicElevated: Color.lerp(acrylicElevated, other.acrylicElevated, t)!,
      surfaceSunken: Color.lerp(surfaceSunken, other.surfaceSunken, t)!,
      hoverSurface: Color.lerp(hoverSurface, other.hoverSurface, t)!,
      surfaceActive: Color.lerp(surfaceActive, other.surfaceActive, t)!,
      acrylicBorder: Color.lerp(acrylicBorder, other.acrylicBorder, t)!,
      hoverBorder: Color.lerp(hoverBorder, other.hoverBorder, t)!,
      specularHighlight:
          Color.lerp(specularHighlight, other.specularHighlight, t)!,
      condensedLightGlow:
          Color.lerp(condensedLightGlow, other.condensedLightGlow, t)!,
      primaryAccent: Color.lerp(primaryAccent, other.primaryAccent, t)!,
      secondaryAqua: Color.lerp(secondaryAqua, other.secondaryAqua, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      heroStart: Color.lerp(heroStart, other.heroStart, t)!,
      heroMid: Color.lerp(heroMid, other.heroMid, t)!,
      heroEnd: Color.lerp(heroEnd, other.heroEnd, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      isDark: t < 0.5 ? isDark : other.isDark,
    );
  }
}

ThemeData buildLivingFlowTheme(Brightness brightness) {
  final tokens = brightness == Brightness.dark
      ? LivingFlowTokens.dark
      : LivingFlowTokens.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: tokens.primaryAccent,
    brightness: brightness,
    surface: tokens.acrylicElevated,
  ).copyWith(
    primary: tokens.primaryAccent,
    secondary: tokens.secondaryAqua,
    surface: tokens.acrylicSurface,
    outline: tokens.acrylicBorder,
    error: tokens.danger,
  );
  final windowsFont =
      !kIsWeb && Platform.isWindows ? 'Segoe UI Variable' : null;
  final fallbacks = const [
    'Segoe UI',
    'Inter',
    'Ubuntu',
    'Cantarell',
    'Noto Sans',
    'Roboto',
    'sans-serif',
  ];

  final baseText = TextTheme(
    displaySmall: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 30,
      fontWeight: FontWeight.w700,
      height: 1.15,
      letterSpacing: -0.8,
      color: tokens.inkPrimary,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
    headlineMedium: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 22,
      fontWeight: FontWeight.w700,
      height: 1.22,
      letterSpacing: -0.5,
      color: tokens.inkPrimary,
    ),
    titleLarge: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 18,
      fontWeight: FontWeight.w600,
      height: 1.28,
      letterSpacing: -0.35,
      color: tokens.inkPrimary,
    ),
    titleMedium: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 15.5,
      fontWeight: FontWeight.w600,
      height: 1.34,
      letterSpacing: -0.15,
      color: tokens.inkPrimary,
    ),
    bodyLarge: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 14.5,
      fontWeight: FontWeight.w400,
      height: 1.52,
      color: tokens.inkPrimary,
    ),
    bodyMedium: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 13.5,
      fontWeight: FontWeight.w400,
      height: 1.48,
      color: tokens.inkSecondary,
    ),
    bodySmall: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      height: 1.42,
      color: tokens.inkMuted,
    ),
    labelLarge: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.1,
      color: tokens.inkPrimary,
    ),
    labelMedium: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.05,
      color: tokens.inkSecondary,
    ),
    labelSmall: TextStyle(
      fontFamily: windowsFont,
      fontFamilyFallback: fallbacks,
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
      color: tokens.inkMuted,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: windowsFont,
    fontFamilyFallback: fallbacks,
    textTheme: baseText,
    scaffoldBackgroundColor: tokens.canvas,
    extensions: [tokens],
    dividerColor: tokens.acrylicBorder,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      foregroundColor: tokens.inkPrimary,
      titleTextStyle: baseText.titleLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: tokens.primaryAccent,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(LivingFlowTokens.radiusSm + 2),
        ),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: tokens.inkPrimary,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        side: BorderSide(color: tokens.acrylicBorder),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(LivingFlowTokens.radiusSm + 2),
        ),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    cardTheme: CardThemeData(
      color: tokens.acrylicSurface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusLg),
        side: BorderSide(color: tokens.acrylicBorder),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.acrylicElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusXl),
        side: BorderSide(color: tokens.acrylicBorder),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: tokens.acrylicElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusMd),
        side: BorderSide(color: tokens.acrylicBorder),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: const TextStyle(
        color: Color(0xFFF1F5F9),
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF151922),
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusSm),
        border: Border.all(color: const Color(0xFF2B3244)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surfaceSunken,
      hintStyle: TextStyle(color: tokens.inkMuted, fontSize: 13.5),
      labelStyle: TextStyle(color: tokens.inkSecondary, fontSize: 12.5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusSm + 2),
        borderSide: BorderSide(color: tokens.acrylicBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusSm + 2),
        borderSide: BorderSide(color: tokens.acrylicBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusSm + 2),
        borderSide: BorderSide(color: tokens.primaryAccent, width: 1.5),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: tokens.isDark
          ? const Color(0xFF1C212D)
          : const Color(0xFF0F141E),
      contentTextStyle: const TextStyle(
        color: Color(0xFFF1F5F9),
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusMd),
        side: BorderSide(
          color: tokens.isDark ? tokens.hoverBorder : Colors.transparent,
        ),
      ),
    ),
  );
}
