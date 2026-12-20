import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/scanit_theme.dart';
import '../theme/scanit_tokens.dart';

/// Stroke icon paths lifted from the v1.1 design (24x24 viewBox,
/// 1.75 px round-cap strokes). Use with [StrokeIcon].
abstract final class ScanItIcons {
  static const String home =
      'M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z';
  static const String files =
      'M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z';
  static const String scan =
      'M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M4 12h16';
  static const String tools =
      'M3 4.5A1.5 1.5 0 0 1 4.5 3h4A1.5 1.5 0 0 1 10 4.5v4A1.5 1.5 0 0 1 8.5 10h-4A1.5 1.5 0 0 1 3 8.5zM14 4.5A1.5 1.5 0 0 1 15.5 3h4A1.5 1.5 0 0 1 21 4.5v4a1.5 1.5 0 0 1-1.5 1.5h-4A1.5 1.5 0 0 1 14 8.5zM3 15.5A1.5 1.5 0 0 1 4.5 14h4a1.5 1.5 0 0 1 1.5 1.5v4A1.5 1.5 0 0 1 8.5 21h-4A1.5 1.5 0 0 1 3 19.5zM14 15.5a1.5 1.5 0 0 1 1.5-1.5h4a1.5 1.5 0 0 1 1.5 1.5v4a1.5 1.5 0 0 1-1.5 1.5h-4a1.5 1.5 0 0 1-1.5-1.5z';
  static const String me =
      'M8 8a4 4 0 1 0 8 0 4 4 0 1 0-8 0M4 21c1.5-4 4.5-6 8-6s6.5 2 8 6';
  static const String search = 'M4 11a7 7 0 1 0 14 0 7 7 0 1 0-14 0M20 20l-4-4';
  static const String document =
      'M14 3H6a1 1 0 0 0-1 1v16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V8zM14 3v5h5';
  static const String back = 'M15 5l-7 7 7 7';
  static const String more = 'M12 5h.01M12 12h.01M12 19h.01';
  static const String bell = 'M6 16V11a6 6 0 0 1 12 0v5l2 2H4zM10 21h4';
}

/// Renders a single-path stroke icon from the design system.
class StrokeIcon extends StatelessWidget {
  const StrokeIcon(
    this.pathData, {
    super.key,
    this.size = 24,
    this.color,
    this.strokeWidth = 1.75,
    this.semanticLabel,
  });

  final String pathData;
  final double size;
  final Color? color;
  final double strokeWidth;
  final String? semanticLabel;

  static String _hex(Color c) {
    final argb = c.toARGB32();
    return '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final resolved =
        color ??
        IconTheme.of(context).color ??
        context.scanItTokens.textPrimary;
    final opacity = resolved.a;
    final svg =
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" '
        'fill="none" stroke="${_hex(resolved)}" stroke-opacity="$opacity" '
        'stroke-width="$strokeWidth" stroke-linecap="round" '
        'stroke-linejoin="round"><path d="$pathData"/></svg>';
    return SizedBox.square(
      dimension: size,
      child: SvgPicture.string(
        svg,
        width: size,
        height: size,
        semanticsLabel: semanticLabel,
        excludeFromSemantics: semanticLabel == null,
      ),
    );
  }
}

/// Uppercase cobalt section label ("QUICK TOOLS").
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final label = Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: 1,
        color: tokens.brandPrimary,
      ),
    );
    if (trailing == null) return Semantics(header: true, child: label);
    return Row(
      children: [
        Expanded(child: Semantics(header: true, child: label)),
        trailing!,
      ],
    );
  }
}

/// Large Space Grotesk page title used at the top of tab screens.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.actions = const []});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: Directionality.of(context) == TextDirection.rtl
                      ? ScanItTheme.fontFamilyUrdu
                      : ScanItTheme.fontFamilyDisplay,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Rounded white search field with a leading magnifier.
class ScanItSearchField extends StatelessWidget {
  const ScanItSearchField({
    super.key,
    required this.hint,
    this.controller,
    this.onChanged,
    this.onTap,
    this.readOnly = false,
    this.autofocus = false,
  });

  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final bool readOnly;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return TextField(
      controller: controller,
      onChanged: onChanged,
      onTap: onTap,
      readOnly: readOnly,
      autofocus: autofocus,
      textInputAction: TextInputAction.search,
      style: TextStyle(fontSize: 15, color: tokens.textPrimary),
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        prefixIcon: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: StrokeIcon(
            ScanItIcons.search,
            size: 20,
            color: tokens.textSecondary,
          ),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 44),
      ),
    );
  }
}

/// Square tool tile: tinted icon well above a two-line label.
class ToolTile extends StatelessWidget {
  const ToolTile({
    super.key,
    required this.label,
    required this.iconPath,
    required this.tint,
    required this.ink,
    required this.onTap,
  });

  final String label;
  final String iconPath;
  final Color tint;
  final Color ink;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: tokens.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ScanItTokens.radiusCard),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 106),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 16, 6, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: dark ? ink.withValues(alpha: 0.18) : tint,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: StrokeIcon(
                      iconPath,
                      color: dark ? Color.lerp(ink, Colors.white, 0.45) : ink,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      color: tokens.textPrimary,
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
