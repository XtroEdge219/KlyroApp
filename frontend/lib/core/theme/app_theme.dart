import 'package:flutter/cupertino.dart'
    show CupertinoThemeData, CupertinoTextThemeData;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppColors {
  AppColors._();

  /// Set from the app root (see `main.dart`) before each rebuild. Every
  /// neutral / glass colour below resolves against it, so a single flag flips
  /// the whole app between light and dark.
  static bool dark = false;

  static Color _c(int light, int darkValue) => Color(dark ? darkValue : light);

  // Primary Emerald Palette (brand colours are the same in both modes)
  static const Color primary = Color(0xFF16A34A);
  static Color get primaryDark => _c(0xFF15803D, 0xFF4ADE80);
  static const Color accentGreen = Color(0xFF4ADE80);
  static Color get primaryLight => _c(0xFFDCFCE7, 0xFF133A25);
  static Color get softMint => _c(0xFFF0FDF4, 0xFF0F2A1B);

  // Material Design 3 Emerald container matches from Stitch tokens
  static const Color stitchPrimary = Color(0xFF006B2C);
  static const Color primaryContainer = Color(0xFF00873A);
  static const Color secondaryContainer = Color(0xFF6DFE9C);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onPrimaryContainer = Color(0xFFF7FFF2);

  // Neutrals (iOS clean HIG palette)
  static Color get background => _c(0xFFF8FAFC, 0xFF0A110E);
  static Color get surface => _c(0xFFFFFFFF, 0xFF16211B);
  static Color get surfaceContainerLow => _c(0xFFF1F5F9, 0xFF1A2620);
  static Color get surfaceContainer => _c(0xFFE2E8F0, 0xFF263229);
  static Color get textPrimary => _c(0xFF111827, 0xFFF2F6F4);
  static Color get textSecondary => _c(0xFF6B7280, 0xFFA7B3AC);
  static Color get textMuted => _c(0xFF9CA3AF, 0xFF7A8780);
  static Color get border => _c(0xFFE5E7EB, 0xFF2A372F);
  static Color get borderLight => _c(0xFFF1F5F9, 0xFF212D26);
  static Color get divider => _c(0xFFE2E8F0, 0xFF2A372F);

  // Liquid glass (translucent surfaces layered over [AppBackdrop])
  static Color get glass => _c(0xB8FFFFFF, 0x24FFFFFF);
  static Color get glassStrong => _c(0xE0FFFFFF, 0x38FFFFFF);
  static Color get glassBorder => _c(0xCCFFFFFF, 0x40FFFFFF);
  static Color get glassEdge => _c(0x1F0B3D22, 0x24FFFFFF);
  static Color get glassShadow => _c(0x1A052E1A, 0x66000000);
  static Color get backdropTop => _c(0xFFDCF1F8, 0xFF0F2A33);
  static Color get backdropMid => _c(0xFFEAF6F2, 0xFF0C1B17);
  static Color get backdropBottom => _c(0xFFF4F8F6, 0xFF08100C);
  // Large curved shapes painted over the backdrop wash: a sky-blue to emerald
  // blend, kept pastel so body text on bare backdrop stays AA.
  static Color get backdropShapeSky => _c(0xFF9FD3F2, 0xFF165A78);
  static Color get backdropShapeMint => _c(0xFF9DE6BD, 0xFF176A44);
  static Color get backdropShapeTeal => _c(0xFF8DDCD0, 0xFF12625E);
  static Color get glassRimBright => _c(0xF2FFFFFF, 0x73FFFFFF);
  static Color get glassRimDim => _c(0x40FFFFFF, 0x14FFFFFF);
  static Color get inkFaint => _c(0x10052E1A, 0x14FFFFFF);
  static Color get inkSoft => _c(0x14052E1A, 0x1FFFFFFF);
  static Color get inkMedium => _c(0x26052E1A, 0x38FFFFFF);
  static Color get inkTrack => _c(0x2E052E1A, 0x47FFFFFF);
  static Color get inkTrackEnd => _c(0x1A052E1A, 0x33FFFFFF);
  static Color get sheetFill => _c(0xB8F4FBF7, 0x9E16211B);

  // Functional Status Colors
  static const Color success = Color(0xFF16A34A);
  static Color get successBg => _c(0xFFDCFCE7, 0xFF123A24);
  static const Color warning = Color(0xFFF59E0B);
  static Color get warningBg => _c(0xFFFEF3C7, 0xFF3A2D0C);
  static const Color error = Color(0xFFEF4444);
  static Color get errorText => _c(0xFFB91C1C, 0xFFFCA5A5);
  static Color get errorBg => _c(0xFFFEE2E2, 0xFF3D1717);
  static const Color info = Color(0xFF3B82F6);
  static Color get infoBg => _c(0xFFDBEAFE, 0xFF13284D);

  // Citation and badge specific colors
  static Color get citationBg => _c(0xFFF0FDF4, 0xFF0F2A1B);
  static Color get citationText => _c(0xFF15803D, 0xFF4ADE80);
  static Color get citationBorder => _c(0xFFBBF7D0, 0xFF1F5236);

  static Color get amberBadgeBg => _c(0xFFFFFBEB, 0xFF33280B);
  static Color get amberBadgeText => _c(0xFFB45309, 0xFFFBBF24);
  static Color get amberBadgeBorder => _c(0xFFFDE68A, 0xFF5A4512);

  static Color get blueBadgeBg => _c(0xFFEFF6FF, 0xFF12254A);
  static Color get blueBadgeText => _c(0xFF1D4ED8, 0xFF93C5FD);
  static Color get blueBadgeBorder => _c(0xFFBFDBFE, 0xFF1E3A6E);
}

class AppRadius {
  AppRadius._();

  static const double sm = 8.0;
  static const double button = 16.0;
  static const double input = 14.0;
  static const double card = 22.0;
  static const double lg = 20.0;
  static const double sheet = 28.0;
  static const double full = 999.0;
}

class AppSpacing {
  AppSpacing._();

  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double standard = 16.0;
  static const double lg = 20.0;
  static const double xl = 24.0;
  static const double xxl = 32.0;
  static const double section = 40.0;
}

class AppShadows {
  AppShadows._();

  /// Soft, layered lift for frosted glass surfaces.
  static List<BoxShadow> get glass => [
    BoxShadow(
      color: AppColors.glassShadow,
      offset: const Offset(0, 10),
      blurRadius: 28,
      spreadRadius: -6,
    ),
    BoxShadow(
      color: AppColors.glassShadow.withValues(
        alpha: AppColors.glassShadow.a * 0.5,
      ),
      offset: const Offset(0, 1),
      blurRadius: 3,
    ),
  ];

  static List<BoxShadow> get card => [
    BoxShadow(
      color: Color(AppColors.dark ? 0x33000000 : 0x08000000),
      offset: const Offset(0, 2),
      blurRadius: 8,
    ),
  ];

  static List<BoxShadow> get float => [
    BoxShadow(
      color: Color(AppColors.dark ? 0x59000000 : 0x14000000),
      offset: const Offset(0, 4),
      blurRadius: 16,
    ),
  ];

  static const List<BoxShadow> primaryGlow = [
    BoxShadow(
      color: Color(0x3316A34A),
      offset: Offset(0, 4),
      blurRadius: 14,
      spreadRadius: 0,
    ),
  ];
}

class AppTypography {
  AppTypography._();

  static TextStyle get largeTitle => GoogleFonts.inter(
    fontSize: 30,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.6,
    color: AppColors.textPrimary,
    height: 1.2,
  );

  static TextStyle get title1 => GoogleFonts.inter(
    fontSize: 24,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    color: AppColors.textPrimary,
    height: 1.25,
  );

  static TextStyle get title2 => GoogleFonts.inter(
    fontSize: 20,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.3,
    color: AppColors.textPrimary,
    height: 1.3,
  );

  static TextStyle get title3 => GoogleFonts.inter(
    fontSize: 18,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
    color: AppColors.textPrimary,
    height: 1.35,
  );

  static TextStyle get headline => GoogleFonts.inter(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
    color: AppColors.textPrimary,
    height: 1.35,
  );

  static TextStyle get body => GoogleFonts.inter(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
    color: AppColors.textPrimary,
    height: 1.45,
  );

  static TextStyle get bodySecondary => GoogleFonts.inter(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
    color: AppColors.textSecondary,
    height: 1.4,
  );

  static TextStyle get caption => GoogleFonts.inter(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
    color: AppColors.textSecondary,
    height: 1.35,
  );

  static TextStyle get footnote => GoogleFonts.inter(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.2,
    color: AppColors.textMuted,
    height: 1.3,
  );

  static TextStyle get button => GoogleFonts.inter(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    color: Colors.white,
  );
}

class AppTheme {
  AppTheme._();

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      primaryColor: AppColors.primary,
      scaffoldBackgroundColor: AppColors.background,
      fontFamily: GoogleFonts.inter().fontFamily,
      colorScheme: ColorScheme(
        brightness: Brightness.light,
        primary: AppColors.primary,
        onPrimary: AppColors.onPrimary,
        primaryContainer: AppColors.primaryLight,
        onPrimaryContainer: AppColors.primaryDark,
        secondary: AppColors.accentGreen,
        onSecondary: AppColors.textPrimary,
        error: AppColors.error,
        onError: Colors.white,
        surface: AppColors.surface,
        onSurface: AppColors.textPrimary,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.background.withValues(alpha: 0.9),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: AppColors.textPrimary, size: 22),
        titleTextStyle: GoogleFonts.inter(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
          side: BorderSide(color: AppColors.border, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: AppColors.divider,
        thickness: 1,
        space: 1,
      ),
    );
  }
}

/// Cupertino theme shared by the app and widget tests.
CupertinoThemeData get appCupertinoTheme => CupertinoThemeData(
  brightness: AppColors.dark ? Brightness.dark : Brightness.light,
  primaryColor: AppColors.primary,
  barBackgroundColor: AppColors.background.withValues(alpha: 0.92),
  scaffoldBackgroundColor: AppColors.background,
  textTheme: CupertinoTextThemeData(
    primaryColor: AppColors.primary,
    textStyle: AppTypography.body.copyWith(fontSize: 17),
    navTitleTextStyle: AppTypography.headline.copyWith(fontSize: 17),
    navLargeTitleTextStyle: AppTypography.largeTitle.copyWith(
      fontSize: 34,
      letterSpacing: -0.8,
    ),
    navActionTextStyle: AppTypography.body.copyWith(
      fontSize: 17,
      color: AppColors.primary,
    ),
  ),
);
