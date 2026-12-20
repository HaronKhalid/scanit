import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/models/models.dart';
import '../../core/storage/vault_storage.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../settings/storage_analyzer.dart';

/// Extra stroke icon paths (24x24) lifted from the v1.1 designs. Circles and
/// rects are expressed as path data so they render through [StrokeIcon].
abstract final class AppIcons {
  static const String gallery =
      'M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zM7 9a2 2 0 1 0 4 0a2 2 0 1 0-4 0M21 15l-5-5L5 21';
  static const String idCard =
      'M5 5h14a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zM7 11a2 2 0 1 0 4 0a2 2 0 1 0-4 0M6 16c.6-1.4 1.7-2 3-2s2.4.6 3 2M14 10h4M14 13h3';
  static const String extractText =
      'M4 8V5h3M17 5h3v3M20 16v3h-3M7 19H4v-3M9 9h6M12 9v7';
  static const String sign =
      'M3 16c3-1 4-8 6-8s0 8 3 8 3-4 5-4 2 2 4 2M3 20h18';
  static const String merge =
      'M5 3h6a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zM11 8h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-6a2 2 0 0 1-2-2v-3';
  static const String compress = 'M4 14h6v6M20 10h-6V4M14 10l7-7M3 21l7-7';
  static const String sort = 'M7 4v16M3 16l4 4 4-4M17 20V4M13 8l4-4 4 4';
  static const String list =
      'M8 6h13M8 12h13M8 18h13M3.5 6h.01M3.5 12h.01M3.5 18h.01';
  static const String select =
      'M8 3h8a5 5 0 0 1 5 5v8a5 5 0 0 1-5 5H8a5 5 0 0 1-5-5V8a5 5 0 0 1 5-5zM8 12l3 3 5-6';
  static const String plus = 'M12 5v14M5 12h14';
  static const String chevronLeft = 'M15 18l-6-6 6-6';
  static const String chevronRight = 'M9 6l6 6-6 6';
  static const String chevronDown = 'M6 9l6 6 6-6';
  static const String close = 'M6 6l12 12M18 6L6 18';
  static const String clock = 'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M12 7v5l3 2';
  static const String rename = 'M4 20h4L19 9l-4-4L4 16zM13 7l4 4';
  static const String move =
      'M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM10 13h6M13 10l3 3-3 3';
  static const String duplicate =
      'M10 8h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-8a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2zM16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3';
  static const String star =
      'M12 3l2.8 5.7 6.2.9-4.5 4.4 1 6.2L12 17.3l-5.5 2.9 1-6.2L3 9.6l6.2-.9z';
  static const String mergeWith =
      'M7 4v5a3 3 0 0 0 3 3h4a3 3 0 0 1 3 3v5M17 4v5a3 3 0 0 1-3 3';
  static const String split = 'M12 3v18M5 7l-2 5 2 5M19 7l2 5-2 5';
  static const String compressAlt = 'M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5';
  static const String lock =
      'M7 11h10a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-6a2 2 0 0 1 2-2zM8 11V8a4 4 0 0 1 8 0v3';
  static const String word =
      'M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8zM14 3v5h5M9 14h6';
  static const String download = 'M12 4v11M7 10l5 5 5-5M5 20h14';
  static const String trash =
      'M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3';
  static const String share =
      'M12 3v12M7 8l5-5 5 5M5 14v5a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-5';
  static const String info =
      'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M12 11v6M12 7.5h.01';
  static const String open =
      'M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12zM9 12a3 3 0 1 0 6 0a3 3 0 1 0-6 0';
  static const String dotsHorizontal = 'M5 12h.01M12 12h.01M19 12h.01';
  static const String dotsVertical = 'M12 5h.01M12 12h.01M12 19h.01';
  static const String check = 'M5 12.5l4.5 4.5L19 7.5';
  static const String theme = 'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M12 3v18';
  static const String globe =
      'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M3 12h18M12 3c2.5 2.5 3.5 5.5 3.5 9s-1 6.5-3.5 9c-2.5-2.5-3.5-5.5-3.5-9s1-6.5 3.5-9z';
  static const String wand =
      'M4 20 15 9M17 3v3M20 6h-3M14 9l1 1M19 11v2M20 12h-2M9 4v2M10 5H8';
  static const String autoCrop =
      'M6 2v14a2 2 0 0 0 2 2h14M2 6h14a2 2 0 0 1 2 2v14';
  static const String photo = 'M4 4h16v16H4zM4 16l5-5 4 4 3-3 4 4';
  static const String shield =
      'M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6zM9 12l2 2 4-4';
  static const String storage =
      'M4 6c0-1.7 3.6-3 8-3s8 1.3 8 3-3.6 3-8 3-8-1.3-8-3zM4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3';
  static const String help =
      'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M9.5 9a2.5 2.5 0 1 1 3.5 2.3c-.6.3-1 .9-1 1.7M12 17h.01';
  static const String camera =
      'M4 8h3l2-3h6l2 3h3v11H4zM9 13a3 3 0 1 0 6 0a3 3 0 1 0-6 0';
  static const String bulb =
      'M9 18h6M10 21h4M12 3a6 6 0 0 0-3.5 10.9V16h7v-2.1A6 6 0 0 0 12 3z';
  static const String ocrDone =
      'M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M8 9h8M8 12h8M8 15h5';
  static const String upload = 'M12 15V4M7 9l5-5 5 5M5 20h14';
  static const String folderOpen =
      'M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v1M3 7v11a2 2 0 0 0 2 2h13l3-8H7l-3 8';
  static const String arrowRight = 'M5 12h14M13 6l6 6-6 6';
  static const String arrowLeft = 'M19 12H5M11 18l-6-6 6-6';
  static const String pages =
      'M8 3h9a2 2 0 0 1 2 2v12M6 7h9a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2z';
  static const String palette =
      'M12 3a9 9 0 1 0 0 18c1.1 0 1.5-.8 1.5-1.5 0-.9-.7-1.2-.7-2.1 0-.8.6-1.4 1.4-1.4H16a5 5 0 0 0 5-5c0-4.4-4-8-9-8zM7.5 11h.01M10 7.5h.01M14.5 7.5h.01';
}

/// A design-system SVG icon with optional fill (e.g. the filled star).
class ShapeIcon extends StatelessWidget {
  const ShapeIcon(
    this.pathData, {
    super.key,
    required this.color,
    this.fill,
    this.size = 22,
    this.strokeWidth = 1.75,
  });

  final String pathData;
  final Color color;
  final Color? fill;
  final double size;
  final double strokeWidth;

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  @override
  Widget build(BuildContext context) {
    final fillAttr = fill == null ? 'none' : _hex(fill!);
    final svg =
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" '
        'fill="$fillAttr" stroke="${_hex(color)}" stroke-width="$strokeWidth" '
        'stroke-linecap="round" stroke-linejoin="round">'
        '<path d="$pathData"/></svg>';
    return SvgPicture.string(svg, width: size, height: size);
  }
}

/// Broad file family used for filters and type badges.
enum DocKind { pdf, image, office }

const Set<String> _officeExtensions = {
  'doc',
  'docx',
  'odt',
  'rtf',
  'txt',
  'ppt',
  'pptx',
  'odp',
  'xls',
  'xlsx',
  'ods',
  'csv',
};

String? _extensionOf(String? relPath) {
  if (relPath == null || relPath.isEmpty) return null;
  final name = relPath.split('/').last;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toLowerCase();
}

/// Classifies a document. Office imports are detected defensively by source
/// type name or file extension so new source types light up automatically.
DocKind docKindOf(ScanDocument doc) {
  final source = doc.sourceType.name.toLowerCase();
  final ext = _extensionOf(doc.importedPdfRelPath);
  if (source.contains('office') ||
      source.contains('word') ||
      source.contains('text') ||
      (ext != null && _officeExtensions.contains(ext))) {
    return DocKind.office;
  }
  if (doc.sourceType == DocumentSourceType.importedImage) return DocKind.image;
  return DocKind.pdf;
}

/// Short uppercase badge label: PDF, JPG, DOCX, PPTX…
String docTypeLabel(ScanDocument doc) {
  switch (docKindOf(doc)) {
    case DocKind.pdf:
      return 'PDF';
    case DocKind.image:
      return 'JPG';
    case DocKind.office:
      final ext = _extensionOf(doc.importedPdfRelPath);
      return (ext ?? 'DOC').toUpperCase();
  }
}

({Color bg, Color fg}) _badgeColors(BuildContext context, ScanDocument doc) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final (Color tint, Color ink) = switch (docKindOf(doc)) {
    DocKind.pdf => (const Color(0xFFE8EEFF), const Color(0xFF1A3BB0)),
    DocKind.image => (const Color(0xFFFFE8DA), const Color(0xFF8A3300)),
    DocKind.office => (ScanItTokens.toolEditTint, const Color(0xFF0E6B3F)),
  };
  if (!dark) return (bg: tint, fg: ink);
  return (
    bg: ink.withValues(alpha: 0.35),
    fg: Color.lerp(ink, Colors.white, 0.7)!,
  );
}

/// Small rounded type badge ("PDF").
class TypeBadge extends StatelessWidget {
  const TypeBadge({super.key, required this.document});

  final ScanDocument document;

  @override
  Widget build(BuildContext context) {
    final colors = _badgeColors(context, document);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        docTypeLabel(document),
        style: TextStyle(
          fontSize: 11,
          height: 16 / 11,
          fontWeight: FontWeight.w700,
          color: colors.fg,
        ),
      ),
    );
  }
}

/// "Today 10:42", "Yesterday", "Dec 16", "Dec 16, 2025".
String friendlyDate(DateTime date, {DateTime? now, bool withTime = true}) {
  final current = now ?? DateTime.now();
  final today = DateTime(current.year, current.month, current.day);
  final day = DateTime(date.year, date.month, date.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) {
    return withTime ? 'Today ${DateFormat.Hm().format(date)}' : 'Today';
  }
  if (diff == 1) return 'Yesterday';
  if (date.year == current.year) return DateFormat.MMMd().format(date);
  return DateFormat.yMMMd().format(date);
}

String pagesLabel(int count) => count == 1 ? '1 page' : '$count pages';

/// Human readable byte size (delegates to the settings formatter).
String formatBytes(int bytes) => formatStorageBytes(bytes);

/// Folder colour presets matching the Files design (tint, ink, fill).
@immutable
class FolderSwatch {
  const FolderSwatch(this.value, this.tint, this.ink, this.fill);

  final int value;
  final Color tint;
  final Color ink;
  final Color fill;
}

const List<FolderSwatch> folderSwatches = [
  FolderSwatch(
    0xFF2350E6,
    Color(0xFFE8EEFF),
    Color(0xFF2350E6),
    Color(0xFFC9D6FF),
  ),
  FolderSwatch(
    0xFFC2520F,
    Color(0xFFFFE8DA),
    Color(0xFFC2520F),
    Color(0xFFFFCBA8),
  ),
  FolderSwatch(
    0xFF138A52,
    Color(0xFFDFF3E8),
    Color(0xFF138A52),
    Color(0xFFB5E2C8),
  ),
  FolderSwatch(
    0xFF6A3FC2,
    Color(0xFFEEE6FB),
    Color(0xFF6A3FC2),
    Color(0xFFD7C6F5),
  ),
  FolderSwatch(
    0xFF0B6B63,
    Color(0xFFDDF2EF),
    Color(0xFF0B6B63),
    Color(0xFFB2DFD9),
  ),
  FolderSwatch(
    0xFFD33A2C,
    Color(0xFFFDE7E4),
    Color(0xFFD33A2C),
    Color(0xFFF7C3BD),
  ),
];

/// Resolves tint/ink/fill colours for a folder, adapting to dark mode.
({Color tint, Color ink, Color fill}) folderColors(
  BuildContext context,
  int colorHex,
) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  FolderSwatch? swatch;
  for (final s in folderSwatches) {
    if (s.value == colorHex) swatch = s;
  }
  final base = Color(colorHex | 0xFF000000);
  final tint = swatch?.tint ?? Color.lerp(base, Colors.white, 0.85)!;
  final ink = swatch?.ink ?? base;
  final fill = swatch?.fill ?? Color.lerp(base, Colors.white, 0.65)!;
  if (!dark) return (tint: tint, ink: ink, fill: fill);
  return (
    tint: ink.withValues(alpha: 0.22),
    ink: Color.lerp(ink, Colors.white, 0.45)!,
    fill: ink.withValues(alpha: 0.4),
  );
}

/// Rounded folder glyph inside a tinted well.
class FolderGlyph extends StatelessWidget {
  const FolderGlyph({
    super.key,
    required this.colorHex,
    this.size = 40,
    this.iconSize = 22,
    this.radius = 12,
  });

  final int colorHex;
  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = folderColors(context, colorHex);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.tint,
        borderRadius: BorderRadius.circular(radius),
      ),
      alignment: Alignment.center,
      child: ShapeIcon(
        ScanItIcons.files,
        color: c.ink,
        fill: c.fill,
        size: iconSize,
      ),
    );
  }
}

/// Square 44dp header icon button with optional outline (design header).
class HeaderIconButton extends StatelessWidget {
  const HeaderIconButton({
    super.key,
    required this.iconPath,
    required this.tooltip,
    required this.onPressed,
    this.outlined = false,
    this.badge = false,
    this.iconSize = 22,
    this.strokeWidth = 1.75,
    this.color,
  });

  final String iconPath;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool outlined;
  final bool badge;
  final double iconSize;
  final double strokeWidth;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final icon = StrokeIcon(
      iconPath,
      size: iconSize,
      strokeWidth: strokeWidth,
      color: onPressed == null
          ? tokens.textMuted
          : (color ?? tokens.textPrimary),
    );
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: Material(
          color: outlined ? tokens.bgSurface : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ScanItTokens.radiusButton),
            side: outlined
                ? BorderSide(color: tokens.borderSubtle)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  icon,
                  if (badge)
                    PositionedDirectional(
                      top: 9,
                      end: 10,
                      child: Container(
                        key: const ValueKey('header-badge-dot'),
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: ScanItTokens.scanOrange,
                          shape: BoxShape.circle,
                          border: Border.all(color: tokens.bgSurface, width: 2),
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

/// Rounded pill filter chip (dark when selected), per the Files design.
class PillChip extends StatelessWidget {
  const PillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.leadingIcon,
    this.trailingIcon,
    this.radius = 999,
    this.accent = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? leadingIcon;
  final String? trailingIcon;
  final double radius;

  /// Use the cobalt-soft selected style (search filters) instead of dark.
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final Color bg;
    final Color fg;
    final Color border;
    if (selected && accent) {
      bg = tokens.brandPrimaryContainer;
      fg = tokens.onBrandPrimaryContainer;
      border = tokens.brandPrimary;
    } else if (selected) {
      bg = tokens.textPrimary;
      fg = tokens.textInverse;
      border = tokens.textPrimary;
    } else {
      bg = tokens.bgSurface;
      fg = tokens.textPrimary;
      border = tokens.borderStrong;
    }
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 36,
            padding: EdgeInsets.only(
              left: leadingIcon == null ? 14 : 10,
              right: trailingIcon == null ? 14 : 10,
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leadingIcon != null) ...[
                  StrokeIcon(
                    leadingIcon!,
                    size: 15,
                    strokeWidth: 2,
                    color: tokens.textSecondary,
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                if (trailingIcon != null) ...[
                  const SizedBox(width: 4),
                  StrokeIcon(
                    trailingIcon!,
                    size: 16,
                    strokeWidth: 2,
                    color: fg,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Section heading in Space Grotesk ("Recent", "Folders").
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: rtl
                      ? ScanItTheme.fontFamilyUrdu
                      : ScanItTheme.fontFamilyDisplay,
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Text-style link button used as a section trailing action.
class LinkButton extends StatelessWidget {
  const LinkButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.iconPath,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? iconPath;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: tokens.brandPrimary,
        minimumSize: const Size(44, 40),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (iconPath != null) ...[
            StrokeIcon(
              iconPath!,
              size: 18,
              strokeWidth: 2,
              color: tokens.brandPrimary,
            ),
            const SizedBox(width: 4),
          ],
          Text(label),
        ],
      ),
    );
  }
}

/// Document thumbnail backed by the vault, falling back to the design's
/// "paper with text lines" placeholder.
class DocThumbnail extends ConsumerStatefulWidget {
  const DocThumbnail({
    super.key,
    required this.document,
    this.width = 40,
    this.height = 52,
    this.radius = ScanItTokens.radiusThumb,
    this.cacheWidth = 160,
  });

  final ScanDocument document;
  final double width;
  final double height;
  final double radius;
  final int cacheWidth;

  @override
  ConsumerState<DocThumbnail> createState() => _DocThumbnailState();
}

class _DocThumbnailState extends ConsumerState<DocThumbnail> {
  Future<File?>? _future;
  String? _resolvedFor;

  String? get _relPath => widget.document.thumbnailRelPath;

  void _ensureFuture() {
    final rel = _relPath;
    final key = '$rel@${widget.document.updatedAt.millisecondsSinceEpoch}';
    if (_resolvedFor == key) return;
    _resolvedFor = key;
    if (rel == null || rel.isEmpty) {
      _future = null;
      return;
    }
    final vault = ref.read(vaultStorageProvider);
    _future = () async {
      try {
        final file = await vault.resolveFile(rel);
        return file.existsSync() ? file : null;
      } catch (_) {
        return null;
      }
    }();
  }

  @override
  Widget build(BuildContext context) {
    _ensureFuture();
    final tokens = context.scanItTokens;
    final placeholder = _PaperPlaceholder(
      width: widget.width,
      height: widget.height,
      label: docKindOf(widget.document) == DocKind.office
          ? docTypeLabel(widget.document)
          : null,
    );
    final future = _future;
    final Widget content = future == null
        ? placeholder
        : FutureBuilder<File?>(
            future: future,
            builder: (context, snapshot) {
              final file = snapshot.data;
              if (file == null) return placeholder;
              return Image.file(
                file,
                width: widget.width,
                height: widget.height,
                cacheWidth: widget.cacheWidth,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => placeholder,
              );
            },
          );
    return Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(color: tokens.borderSubtle),
        color: tokens.bgSurface,
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}

class _PaperPlaceholder extends StatelessWidget {
  const _PaperPlaceholder({
    required this.width,
    required this.height,
    this.label,
  });

  final double width;
  final double height;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final strong = dark ? tokens.textMuted : const Color(0xFF8C96AB);
    final soft = dark ? tokens.borderStrong : const Color(0xFFC9D1E0);
    final scale = (width / 40).clamp(0.6, 3.0);
    final lineH = (3 * scale).clamp(2.0, 5.0);
    final widths = [0.7, 1.0, 1.0, 0.55, 1.0, 0.8, 1.0, 0.6];
    final showLabel = label != null && height >= 80;
    final labelSpace = showLabel ? 18 * scale.clamp(1.0, 1.6) : 0.0;
    final available = height - 16 * scale - labelSpace - 2;
    final count = (available / (lineH + 4 * scale)).floor().clamp(0, 8);
    return ColoredBox(
      color: dark ? tokens.bgSurfaceElevated : const Color(0xFFFBFCFE),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 6 * scale,
          vertical: 8 * scale,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < count; i++) ...[
              FractionallySizedBox(
                widthFactor: widths[i % widths.length],
                child: Container(
                  height: lineH,
                  decoration: BoxDecoration(
                    color: i == 0 ? strong : soft,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              SizedBox(height: 4 * scale),
            ],
            if (showLabel) ...[
              const Spacer(),
              Text(
                label!,
                style: TextStyle(
                  fontSize: 10 * scale.clamp(1.0, 1.6),
                  fontWeight: FontWeight.w700,
                  color: tokens.brandPrimary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Selection checkbox circle used in multi-select mode.
class SelectionMark extends StatelessWidget {
  const SelectionMark({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? tokens.brandPrimary : tokens.bgSurface,
        border: Border.all(
          color: selected ? tokens.brandPrimary : tokens.borderStrong,
          width: 2,
        ),
      ),
      alignment: Alignment.center,
      child: selected
          ? StrokeIcon(
              AppIcons.check,
              size: 16,
              strokeWidth: 2.5,
              color: tokens.onBrandPrimary,
            )
          : null,
    );
  }
}

/// Card row used in Home "Recent", Search results and lists: thumbnail,
/// title, type badge + meta line and a trailing "more" button.
class DocumentRowCard extends StatelessWidget {
  const DocumentRowCard({
    super.key,
    required this.document,
    required this.onTap,
    this.meta,
    this.onMore,
    this.onLongPress,
    this.trailingText,
    this.selectionMode = false,
    this.selected = false,
    this.starred = false,
    this.showBadge = true,
    this.titleWidget,
    this.extra,
    this.framed = true,
  });

  final ScanDocument document;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;
  final String? meta;
  final String? trailingText;
  final bool selectionMode;
  final bool selected;
  final bool starred;
  final bool showBadge;
  final Widget? titleWidget;
  final Widget? extra;

  /// Draw the white card frame (false inside a grouped list).
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final metaText =
        meta ??
        '${pagesLabel(document.pageCount)} · ${friendlyDate(document.updatedAt)}';
    final body = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 4, 8),
        child: Row(
          crossAxisAlignment: extra == null
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            if (selectionMode) ...[
              SelectionMark(selected: selected),
              const SizedBox(width: 10),
            ],
            DocThumbnail(document: document),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child:
                            titleWidget ??
                            Text(
                              document.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                height: 20 / 15,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                      ),
                      if (starred) ...[
                        const SizedBox(width: 4),
                        const ShapeIcon(
                          AppIcons.star,
                          size: 14,
                          color: ScanItTokens.scanOrange,
                          fill: ScanItTokens.scanOrange,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (showBadge) ...[
                        TypeBadge(document: document),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 18 / 13,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  ?extra,
                ],
              ),
            ),
            if (trailingText != null) ...[
              const SizedBox(width: 8),
              Text(
                trailingText!,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: tokens.textSecondary,
                ),
              ),
            ],
            if (onMore != null && !selectionMode)
              IconButton(
                onPressed: onMore,
                tooltip: 'More options for ${document.title}',
                icon: StrokeIcon(
                  AppIcons.dotsVertical,
                  size: 20,
                  strokeWidth: 3.6,
                  color: tokens.textSecondary,
                ),
              )
            else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
    if (!framed) {
      return Material(color: Colors.transparent, child: body);
    }
    return Material(
      color: selected ? tokens.brandPrimaryContainer : tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        side: BorderSide(
          color: selected ? tokens.brandPrimary : tokens.borderSubtle,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: body,
    );
  }
}

/// Grid card for the Files screen: large thumbnail, badge, title, meta.
class DocumentGridCard extends StatelessWidget {
  const DocumentGridCard({
    super.key,
    required this.document,
    required this.onTap,
    this.onLongPress,
    this.onMore,
    this.selectionMode = false,
    this.selected = false,
    this.starred = false,
  });

  final ScanDocument document;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;
  final bool selectionMode;
  final bool selected;
  final bool starred;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Material(
      color: selected ? tokens.brandPrimaryContainer : tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        side: BorderSide(
          color: selected ? tokens.brandPrimary : tokens.borderSubtle,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.bgSurfaceElevated,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.bottomCenter,
                        padding: const EdgeInsets.only(top: 10),
                        child: LayoutBuilder(
                          builder: (context, c) {
                            final h = c.maxHeight;
                            final w = (h * 0.82).clamp(40.0, c.maxWidth - 16);
                            return DocThumbnail(
                              document: document,
                              width: w,
                              height: h,
                              radius: 4,
                              cacheWidth: 320,
                            );
                          },
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      top: 6,
                      start: 6,
                      child: TypeBadge(document: document),
                    ),
                    if (selectionMode)
                      PositionedDirectional(
                        top: 6,
                        end: 6,
                        child: SelectionMark(selected: selected),
                      )
                    else if (starred)
                      const PositionedDirectional(
                        top: 6,
                        end: 6,
                        child: ShapeIcon(
                          AppIcons.star,
                          size: 18,
                          color: ScanItTokens.scanOrange,
                          fill: ScanItTokens.scanOrange,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          document.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            height: 18 / 14,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${friendlyDate(document.updatedAt, withTime: false)} · ${pagesLabel(document.pageCount)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 16 / 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onMore != null && !selectionMode)
                    SizedBox(
                      width: 32,
                      height: 36,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: onMore,
                        tooltip: 'More options for ${document.title}',
                        icon: StrokeIcon(
                          AppIcons.dotsVertical,
                          size: 18,
                          strokeWidth: 3.6,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Folder tile (Files design): tinted folder glyph, name and file count.
class FolderTile extends StatelessWidget {
  const FolderTile({
    super.key,
    required this.folder,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
  });

  final Folder folder;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Material(
      color: tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              FolderGlyph(colorHex: folder.colorHex),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      folder.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 16 / 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom action bar shown while multi-selecting documents.
class SelectionActionBar extends StatelessWidget {
  const SelectionActionBar({super.key, required this.actions});

  final List<SelectionAction> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Material(
      color: tokens.bgSurface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: tokens.borderSubtle)),
          ),
          child: Row(
            children: [
              for (final a in actions)
                Expanded(
                  child: Semantics(
                    button: true,
                    label: a.label,
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: a.onTap,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          StrokeIcon(
                            a.iconPath,
                            size: 22,
                            color: a.onTap == null
                                ? tokens.textMuted
                                : (a.destructive
                                      ? tokens.statusDanger
                                      : tokens.textPrimary),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            a.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: a.onTap == null
                                  ? tokens.textMuted
                                  : (a.destructive
                                        ? tokens.statusDanger
                                        : tokens.textPrimary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

@immutable
class SelectionAction {
  const SelectionAction({
    required this.label,
    required this.iconPath,
    required this.onTap,
    this.destructive = false,
  });

  final String label;
  final String iconPath;
  final VoidCallback? onTap;
  final bool destructive;
}

/// Utility: fire-and-forget helper with lint-friendly semantics.
void fireAndForget(Future<void> future) => unawaited(future);
