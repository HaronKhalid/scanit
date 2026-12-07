import 'package:flutter/material.dart';

/// Design tokens synchronized with `design/design-system/tokens.json`.
@immutable
class ScanItTokens extends ThemeExtension<ScanItTokens> {
  const ScanItTokens({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgSurfaceElevated,
    required this.bgSurfaceSunken,
    required this.bgScrim,
    required this.borderSubtle,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textInverse,
    required this.brandPrimary,
    required this.brandPrimaryHover,
    required this.brandPrimaryContainer,
    required this.onBrandPrimary,
    required this.onBrandPrimaryContainer,
    required this.brandSecondary,
    required this.brandSecondaryContainer,
    required this.onBrandSecondary,
    required this.onBrandSecondaryContainer,
    required this.statusSuccess,
    required this.statusSuccessContainer,
    required this.onStatusSuccess,
    required this.statusWarning,
    required this.statusWarningContainer,
    required this.onStatusWarning,
    required this.statusDanger,
    required this.statusDangerContainer,
    required this.onStatusDanger,
    required this.statusInfo,
    required this.statusInfoContainer,
    required this.onStatusInfo,
    required this.scannerOverlay,
    required this.scannerQuadStroke,
    required this.scannerQuadFill,
    required this.ocrHighlightFill,
    required this.ocrHighlightActiveFill,
  });

  final Color bgCanvas;
  final Color bgSurface;
  final Color bgSurfaceElevated;
  final Color bgSurfaceSunken;
  final Color bgScrim;
  final Color borderSubtle;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textInverse;
  final Color brandPrimary;
  final Color brandPrimaryHover;
  final Color brandPrimaryContainer;
  final Color onBrandPrimary;
  final Color onBrandPrimaryContainer;
  final Color brandSecondary;
  final Color brandSecondaryContainer;
  final Color onBrandSecondary;
  final Color onBrandSecondaryContainer;
  final Color statusSuccess;
  final Color statusSuccessContainer;
  final Color onStatusSuccess;
  final Color statusWarning;
  final Color statusWarningContainer;
  final Color onStatusWarning;
  final Color statusDanger;
  final Color statusDangerContainer;
  final Color onStatusDanger;
  final Color statusInfo;
  final Color statusInfoContainer;
  final Color onStatusInfo;
  final Color scannerOverlay;
  final Color scannerQuadStroke;
  final Color scannerQuadFill;
  final Color ocrHighlightFill;
  final Color ocrHighlightActiveFill;

  // Spacing scale (dp)
  static const double spaceXs = 4;
  static const double spaceSm = 8;
  static const double spaceMd = 12;
  static const double spaceLg = 16;
  static const double spaceXl = 20;
  static const double spaceXxl = 24;
  static const double spaceXxxl = 32;
  static const double spaceSection = 48;
  static const double gutterPhone = 16;
  static const double gutterTablet = 24;

  // Radii scale (dp)
  static const double radiusXs = 4;
  static const double radiusSm = 8;
  static const double radiusMd = 12;
  static const double radiusLg = 16;
  static const double radiusXl = 24;
  static const double radiusFull = 9999;

  // Breakpoints (dp)
  static const double phoneCompactMax = 599;
  static const double tabletMediumMin = 600;
  static const double tabletExpandedMin = 840;

  // Component sizing (dp)
  static const double minTouchTarget = 48;
  static const double appBarHeight = 64;
  static const double bottomNavHeight = 72;
  static const double navRailWidth = 80;
  static const double fabSize = 56;
  static const double shutterButtonSize = 72;
  static const double cropHandleVisual = 24;
  static const double cropHandleHitTarget = 48;
  static const double documentCardAspectRatio = 0.72;

  static const ScanItTokens light = ScanItTokens(
    bgCanvas: Color(0xFFF7F9FC),
    bgSurface: Color(0xFFFFFFFF),
    bgSurfaceElevated: Color(0xFFEEF2F7),
    bgSurfaceSunken: Color(0xFFE2E8F0),
    bgScrim: Color(0x7A0F172A),
    borderSubtle: Color(0xFFCBD5E1),
    borderStrong: Color(0xFF94A3B8),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    textMuted: Color(0xFF475569),
    textInverse: Color(0xFFFFFFFF),
    brandPrimary: Color(0xFF0B6B63),
    brandPrimaryHover: Color(0xFF09564F),
    brandPrimaryContainer: Color(0xFFCCFBF1),
    onBrandPrimary: Color(0xFFFFFFFF),
    onBrandPrimaryContainer: Color(0xFF064E48),
    brandSecondary: Color(0xFF1D4ED8),
    brandSecondaryContainer: Color(0xFFDBEAFE),
    onBrandSecondary: Color(0xFFFFFFFF),
    onBrandSecondaryContainer: Color(0xFF1E3A8A),
    statusSuccess: Color(0xFF15803D),
    statusSuccessContainer: Color(0xFFDCFCE7),
    onStatusSuccess: Color(0xFFFFFFFF),
    statusWarning: Color(0xFFB45309),
    statusWarningContainer: Color(0xFFFEF3C7),
    onStatusWarning: Color(0xFFFFFFFF),
    statusDanger: Color(0xFFB91C1C),
    statusDangerContainer: Color(0xFFFEE2E2),
    onStatusDanger: Color(0xFFFFFFFF),
    statusInfo: Color(0xFF0369A1),
    statusInfoContainer: Color(0xFFE0F2FE),
    onStatusInfo: Color(0xFFFFFFFF),
    scannerOverlay: Color(0x8F070D14),
    scannerQuadStroke: Color(0xFF14B8A6),
    scannerQuadFill: Color(0x2E14B8A6),
    ocrHighlightFill: Color(0x6BFACC15),
    ocrHighlightActiveFill: Color(0x85F97316),
  );

  static const ScanItTokens dark = ScanItTokens(
    bgCanvas: Color(0xFF0B1118),
    bgSurface: Color(0xFF131C26),
    bgSurfaceElevated: Color(0xFF1B2634),
    bgSurfaceSunken: Color(0xFF070B10),
    bgScrim: Color(0xB802060C),
    borderSubtle: Color(0xFF273445),
    borderStrong: Color(0xFF475569),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFFCBD5E1),
    textMuted: Color(0xFF94A3B8),
    textInverse: Color(0xFF0B1118),
    brandPrimary: Color(0xFF2DD4BF),
    brandPrimaryHover: Color(0xFF5EEAD4),
    brandPrimaryContainer: Color(0xFF0F3D39),
    onBrandPrimary: Color(0xFF042F2E),
    onBrandPrimaryContainer: Color(0xFF99F6E4),
    brandSecondary: Color(0xFF60A5FA),
    brandSecondaryContainer: Color(0xFF1E3A5F),
    onBrandSecondary: Color(0xFF0B1118),
    onBrandSecondaryContainer: Color(0xFFDBEAFE),
    statusSuccess: Color(0xFF4ADE80),
    statusSuccessContainer: Color(0xFF143823),
    onStatusSuccess: Color(0xFF052E16),
    statusWarning: Color(0xFFFBBF24),
    statusWarningContainer: Color(0xFF3F2A0B),
    onStatusWarning: Color(0xFF271A03),
    statusDanger: Color(0xFFF87171),
    statusDangerContainer: Color(0xFF451A1A),
    onStatusDanger: Color(0xFF2B0B0B),
    statusInfo: Color(0xFF38BDF8),
    statusInfoContainer: Color(0xFF0C3248),
    onStatusInfo: Color(0xFF041E2B),
    scannerOverlay: Color(0xAD04080E),
    scannerQuadStroke: Color(0xFF2DD4BF),
    scannerQuadFill: Color(0x332DD4BF),
    ocrHighlightFill: Color(0x5CFACC15),
    ocrHighlightActiveFill: Color(0x80FB923C),
  );

  @override
  ScanItTokens copyWith({
    Color? bgCanvas,
    Color? bgSurface,
    Color? bgSurfaceElevated,
    Color? bgSurfaceSunken,
    Color? bgScrim,
    Color? borderSubtle,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? textInverse,
    Color? brandPrimary,
    Color? brandPrimaryHover,
    Color? brandPrimaryContainer,
    Color? onBrandPrimary,
    Color? onBrandPrimaryContainer,
    Color? brandSecondary,
    Color? brandSecondaryContainer,
    Color? onBrandSecondary,
    Color? onBrandSecondaryContainer,
    Color? statusSuccess,
    Color? statusSuccessContainer,
    Color? onStatusSuccess,
    Color? statusWarning,
    Color? statusWarningContainer,
    Color? onStatusWarning,
    Color? statusDanger,
    Color? statusDangerContainer,
    Color? onStatusDanger,
    Color? statusInfo,
    Color? statusInfoContainer,
    Color? onStatusInfo,
    Color? scannerOverlay,
    Color? scannerQuadStroke,
    Color? scannerQuadFill,
    Color? ocrHighlightFill,
    Color? ocrHighlightActiveFill,
  }) {
    return ScanItTokens(
      bgCanvas: bgCanvas ?? this.bgCanvas,
      bgSurface: bgSurface ?? this.bgSurface,
      bgSurfaceElevated: bgSurfaceElevated ?? this.bgSurfaceElevated,
      bgSurfaceSunken: bgSurfaceSunken ?? this.bgSurfaceSunken,
      bgScrim: bgScrim ?? this.bgScrim,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      textInverse: textInverse ?? this.textInverse,
      brandPrimary: brandPrimary ?? this.brandPrimary,
      brandPrimaryHover: brandPrimaryHover ?? this.brandPrimaryHover,
      brandPrimaryContainer:
          brandPrimaryContainer ?? this.brandPrimaryContainer,
      onBrandPrimary: onBrandPrimary ?? this.onBrandPrimary,
      onBrandPrimaryContainer:
          onBrandPrimaryContainer ?? this.onBrandPrimaryContainer,
      brandSecondary: brandSecondary ?? this.brandSecondary,
      brandSecondaryContainer:
          brandSecondaryContainer ?? this.brandSecondaryContainer,
      onBrandSecondary: onBrandSecondary ?? this.onBrandSecondary,
      onBrandSecondaryContainer:
          onBrandSecondaryContainer ?? this.onBrandSecondaryContainer,
      statusSuccess: statusSuccess ?? this.statusSuccess,
      statusSuccessContainer:
          statusSuccessContainer ?? this.statusSuccessContainer,
      onStatusSuccess: onStatusSuccess ?? this.onStatusSuccess,
      statusWarning: statusWarning ?? this.statusWarning,
      statusWarningContainer:
          statusWarningContainer ?? this.statusWarningContainer,
      onStatusWarning: onStatusWarning ?? this.onStatusWarning,
      statusDanger: statusDanger ?? this.statusDanger,
      statusDangerContainer:
          statusDangerContainer ?? this.statusDangerContainer,
      onStatusDanger: onStatusDanger ?? this.onStatusDanger,
      statusInfo: statusInfo ?? this.statusInfo,
      statusInfoContainer: statusInfoContainer ?? this.statusInfoContainer,
      onStatusInfo: onStatusInfo ?? this.onStatusInfo,
      scannerOverlay: scannerOverlay ?? this.scannerOverlay,
      scannerQuadStroke: scannerQuadStroke ?? this.scannerQuadStroke,
      scannerQuadFill: scannerQuadFill ?? this.scannerQuadFill,
      ocrHighlightFill: ocrHighlightFill ?? this.ocrHighlightFill,
      ocrHighlightActiveFill:
          ocrHighlightActiveFill ?? this.ocrHighlightActiveFill,
    );
  }

  @override
  ScanItTokens lerp(ThemeExtension<ScanItTokens>? other, double t) {
    if (other is! ScanItTokens) return this;
    return ScanItTokens(
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t)!,
      bgSurface: Color.lerp(bgSurface, other.bgSurface, t)!,
      bgSurfaceElevated: Color.lerp(
        bgSurfaceElevated,
        other.bgSurfaceElevated,
        t,
      )!,
      bgSurfaceSunken: Color.lerp(bgSurfaceSunken, other.bgSurfaceSunken, t)!,
      bgScrim: Color.lerp(bgScrim, other.bgScrim, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textInverse: Color.lerp(textInverse, other.textInverse, t)!,
      brandPrimary: Color.lerp(brandPrimary, other.brandPrimary, t)!,
      brandPrimaryHover: Color.lerp(
        brandPrimaryHover,
        other.brandPrimaryHover,
        t,
      )!,
      brandPrimaryContainer: Color.lerp(
        brandPrimaryContainer,
        other.brandPrimaryContainer,
        t,
      )!,
      onBrandPrimary: Color.lerp(onBrandPrimary, other.onBrandPrimary, t)!,
      onBrandPrimaryContainer: Color.lerp(
        onBrandPrimaryContainer,
        other.onBrandPrimaryContainer,
        t,
      )!,
      brandSecondary: Color.lerp(brandSecondary, other.brandSecondary, t)!,
      brandSecondaryContainer: Color.lerp(
        brandSecondaryContainer,
        other.brandSecondaryContainer,
        t,
      )!,
      onBrandSecondary: Color.lerp(
        onBrandSecondary,
        other.onBrandSecondary,
        t,
      )!,
      onBrandSecondaryContainer: Color.lerp(
        onBrandSecondaryContainer,
        other.onBrandSecondaryContainer,
        t,
      )!,
      statusSuccess: Color.lerp(statusSuccess, other.statusSuccess, t)!,
      statusSuccessContainer: Color.lerp(
        statusSuccessContainer,
        other.statusSuccessContainer,
        t,
      )!,
      onStatusSuccess: Color.lerp(onStatusSuccess, other.onStatusSuccess, t)!,
      statusWarning: Color.lerp(statusWarning, other.statusWarning, t)!,
      statusWarningContainer: Color.lerp(
        statusWarningContainer,
        other.statusWarningContainer,
        t,
      )!,
      onStatusWarning: Color.lerp(onStatusWarning, other.onStatusWarning, t)!,
      statusDanger: Color.lerp(statusDanger, other.statusDanger, t)!,
      statusDangerContainer: Color.lerp(
        statusDangerContainer,
        other.statusDangerContainer,
        t,
      )!,
      onStatusDanger: Color.lerp(onStatusDanger, other.onStatusDanger, t)!,
      statusInfo: Color.lerp(statusInfo, other.statusInfo, t)!,
      statusInfoContainer: Color.lerp(
        statusInfoContainer,
        other.statusInfoContainer,
        t,
      )!,
      onStatusInfo: Color.lerp(onStatusInfo, other.onStatusInfo, t)!,
      scannerOverlay: Color.lerp(scannerOverlay, other.scannerOverlay, t)!,
      scannerQuadStroke: Color.lerp(
        scannerQuadStroke,
        other.scannerQuadStroke,
        t,
      )!,
      scannerQuadFill: Color.lerp(scannerQuadFill, other.scannerQuadFill, t)!,
      ocrHighlightFill: Color.lerp(
        ocrHighlightFill,
        other.ocrHighlightFill,
        t,
      )!,
      ocrHighlightActiveFill: Color.lerp(
        ocrHighlightActiveFill,
        other.ocrHighlightActiveFill,
        t,
      )!,
    );
  }
}

extension ScanItTokensContext on BuildContext {
  ScanItTokens get scanItTokens =>
      Theme.of(this).extension<ScanItTokens>() ?? ScanItTokens.light;
}
