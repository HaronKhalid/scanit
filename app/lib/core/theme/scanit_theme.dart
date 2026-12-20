import 'package:flutter/material.dart';

import 'scanit_tokens.dart';

/// Material 3 Light and Dark themes derived from [ScanItTokens].
abstract final class ScanItTheme {
  static const String fontFamilyLatin = 'Inter';
  static const String fontFamilyUrdu = 'Noto Naskh Arabic';
  static const String fontFamilyDisplay = 'Space Grotesk';
  static const List<String> fontFallback = [fontFamilyUrdu];

  static ThemeData light({bool isRtl = false}) =>
      _build(Brightness.light, ScanItTokens.light, isRtl: isRtl);

  static ThemeData dark({bool isRtl = false}) =>
      _build(Brightness.dark, ScanItTokens.dark, isRtl: isRtl);

  static TextStyle urduBodyStyle(BuildContext context) {
    final tokens = context.scanItTokens;
    return TextStyle(
      fontFamily: fontFamilyUrdu,
      fontFamilyFallback: const [fontFamilyLatin],
      fontSize: 17,
      height: 30 / 17,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: tokens.textPrimary,
    );
  }

  static ThemeData _build(
    Brightness brightness,
    ScanItTokens tokens, {
    required bool isRtl,
  }) {
    final primaryFont = isRtl ? fontFamilyUrdu : fontFamilyLatin;
    final displayFont = isRtl ? fontFamilyUrdu : fontFamilyDisplay;
    final fallbackFonts = isRtl
        ? const [fontFamilyLatin]
        : const [fontFamilyUrdu];

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: tokens.brandPrimary,
      onPrimary: tokens.onBrandPrimary,
      primaryContainer: tokens.brandPrimaryContainer,
      onPrimaryContainer: tokens.onBrandPrimaryContainer,
      secondary: tokens.brandSecondary,
      onSecondary: tokens.onBrandSecondary,
      secondaryContainer: tokens.brandSecondaryContainer,
      onSecondaryContainer: tokens.onBrandSecondaryContainer,
      tertiary: tokens.statusInfo,
      onTertiary: tokens.onStatusInfo,
      tertiaryContainer: tokens.statusInfoContainer,
      onTertiaryContainer: tokens.textPrimary,
      error: tokens.statusDanger,
      onError: tokens.onStatusDanger,
      errorContainer: tokens.statusDangerContainer,
      onErrorContainer: tokens.textPrimary,
      surface: tokens.bgSurface,
      onSurface: tokens.textPrimary,
      onSurfaceVariant: tokens.textSecondary,
      surfaceContainerLowest: tokens.bgSurfaceSunken,
      surfaceContainerLow: tokens.bgCanvas,
      surfaceContainer: tokens.bgSurface,
      surfaceContainerHigh: tokens.bgSurfaceElevated,
      surfaceContainerHighest: tokens.bgSurfaceSunken,
      outline: tokens.borderStrong,
      outlineVariant: tokens.borderSubtle,
      shadow: const Color(0xFF0F172A),
      scrim: tokens.bgScrim,
      inverseSurface: tokens.textPrimary,
      onInverseSurface: tokens.textInverse,
      inversePrimary: tokens.brandPrimaryHover,
    );

    final textTheme = TextTheme(
      displayLarge: TextStyle(
        fontFamily: displayFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 32,
        height: 40 / 32,
        fontWeight: FontWeight.w700,
        letterSpacing: isRtl ? 0 : -0.5,
        color: tokens.textPrimary,
      ),
      headlineMedium: TextStyle(
        fontFamily: displayFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 24,
        height: 32 / 24,
        fontWeight: FontWeight.w700,
        letterSpacing: isRtl ? 0 : -0.25,
        color: tokens.textPrimary,
      ),
      titleLarge: TextStyle(
        fontFamily: displayFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 22,
        height: 28 / 22,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
        color: tokens.textPrimary,
      ),
      titleMedium: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 16,
        height: 24 / 16,
        fontWeight: FontWeight.w600,
        letterSpacing: isRtl ? 0 : 0.1,
        color: tokens.textPrimary,
      ),
      bodyLarge: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: isRtl ? 17 : 16,
        height: isRtl ? (30 / 17) : (24 / 16),
        fontWeight: FontWeight.w400,
        letterSpacing: isRtl ? 0 : 0.15,
        color: tokens.textPrimary,
      ),
      bodyMedium: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 14,
        height: isRtl ? (24 / 14) : (20 / 14),
        fontWeight: FontWeight.w400,
        letterSpacing: isRtl ? 0 : 0.2,
        color: tokens.textSecondary,
      ),
      labelLarge: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 14,
        height: 20 / 14,
        fontWeight: FontWeight.w600,
        letterSpacing: isRtl ? 0 : 0.1,
        color: tokens.textPrimary,
      ),
      labelSmall: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 12,
        height: 16 / 12,
        fontWeight: FontWeight.w600,
        letterSpacing: isRtl ? 0 : 0.4,
        color: tokens.textSecondary,
      ),
      bodySmall: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: fallbackFonts,
        fontSize: 12,
        height: 16 / 12,
        fontWeight: FontWeight.w400,
        letterSpacing: isRtl ? 0 : 0.3,
        color: tokens.textMuted,
      ),
    );

    const minButtonSize = Size(
      ScanItTokens.minTouchTarget,
      ScanItTokens.minTouchTarget,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.bgCanvas,
      fontFamily: primaryFont,
      fontFamilyFallback: fallbackFonts,
      textTheme: textTheme,
      extensions: [tokens],
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.bgSurface,
        foregroundColor: tokens.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        toolbarHeight: ScanItTokens.appBarHeight,
        titleTextStyle: textTheme.titleLarge,
        iconTheme: IconThemeData(color: tokens.textPrimary, size: 24),
      ),
      cardTheme: CardThemeData(
        color: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
          side: BorderSide(color: tokens.borderSubtle, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: tokens.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: minButtonSize,
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: minButtonSize,
          backgroundColor: tokens.brandPrimary,
          foregroundColor: tokens.onBrandPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: minButtonSize,
          foregroundColor: tokens.brandPrimary,
          side: BorderSide(color: tokens.borderStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: minButtonSize,
          foregroundColor: tokens.brandPrimary,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: tokens.brandPrimary,
        foregroundColor: tokens.onBrandPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        height: ScanItTokens.bottomNavHeight,
        indicatorColor: tokens.brandPrimaryContainer,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected
                ? tokens.onBrandPrimaryContainer
                : tokens.textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return textTheme.labelSmall!.copyWith(
            color: selected ? tokens.brandPrimary : tokens.textSecondary,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.bgSurface,
        indicatorColor: tokens.brandPrimaryContainer,
        selectedIconTheme: IconThemeData(color: tokens.onBrandPrimaryContainer),
        unselectedIconTheme: IconThemeData(color: tokens.textSecondary),
        selectedLabelTextStyle: textTheme.labelSmall!.copyWith(
          color: tokens.brandPrimary,
        ),
        unselectedLabelTextStyle: textTheme.labelSmall!.copyWith(
          color: tokens.textSecondary,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(ScanItTokens.radiusSheet),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusSheet),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: tokens.bgSurface,
        selectedColor: tokens.textPrimary,
        side: BorderSide(color: tokens.borderStrong),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusFull),
        ),
        labelStyle: textTheme.labelLarge,
        secondaryLabelStyle: textTheme.labelLarge!.copyWith(
          color: tokens.bgSurface,
        ),
        showCheckmark: false,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: tokens.textPrimary,
        contentTextStyle: textTheme.bodyMedium!.copyWith(
          color: tokens.textInverse,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.bgSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
          borderSide: BorderSide(color: tokens.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
          borderSide: BorderSide(color: tokens.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
          borderSide: BorderSide(color: tokens.brandPrimary, width: 2),
        ),
      ),
    );
  }
}
