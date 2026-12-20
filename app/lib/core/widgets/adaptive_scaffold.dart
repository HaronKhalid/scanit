import 'package:flutter/material.dart';

import '../theme/scanit_tokens.dart';
import 'scanit_ui.dart';

/// Destination descriptor for [AdaptiveScaffold].
@immutable
class AdaptiveDestination {
  const AdaptiveDestination({
    required this.label,
    required this.iconPath,
    required this.route,
  });

  final String label;

  /// Stroke path (see [ScanItIcons]).
  final String iconPath;
  final String route;
}

/// Responsive navigation shell (v1.1 design):
/// - `< 600dp` (phone): [ScanItBottomBar] with a raised centre Scan button
///   between the first and second half of [destinations].
/// - `>= 600dp` (tablet): start-edge [NavigationRail] with Scan on top.
class AdaptiveScaffold extends StatelessWidget {
  const AdaptiveScaffold({
    super.key,
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    required this.body,
    this.onScanPressed,
    this.scanLabel = 'Scan',
  });

  final int selectedIndex;
  final List<AdaptiveDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final Widget body;
  final VoidCallback? onScanPressed;
  final String scanLabel;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= ScanItTokens.tabletMediumMin;
    final tokens = context.scanItTokens;

    if (useRail) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              minWidth: ScanItTokens.navRailWidth,
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              labelType: NavigationRailLabelType.all,
              leading: onScanPressed == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(
                        top: ScanItTokens.spaceMd,
                        bottom: ScanItTokens.spaceLg,
                      ),
                      child: _ScanButton(
                        label: scanLabel,
                        onPressed: onScanPressed!,
                      ),
                    ),
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(
                    icon: StrokeIcon(d.iconPath, color: tokens.textSecondary),
                    selectedIcon: StrokeIcon(
                      d.iconPath,
                      color: tokens.brandPrimary,
                    ),
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: ScanItBottomBar(
        selectedIndex: selectedIndex,
        destinations: destinations,
        onDestinationSelected: onDestinationSelected,
        onScanPressed: onScanPressed,
        scanLabel: scanLabel,
      ),
    );
  }
}

/// Phone tab bar: Home · Files · [Scan] · Tools · Me.
class ScanItBottomBar extends StatelessWidget {
  const ScanItBottomBar({
    super.key,
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    this.onScanPressed,
    this.scanLabel = 'Scan',
  });

  final int selectedIndex;
  final List<AdaptiveDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback? onScanPressed;
  final String scanLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final half = (destinations.length / 2).ceil();
    Widget item(int i) => Expanded(
      child: _TabItem(
        destination: destinations[i],
        selected: i == selectedIndex,
        onTap: () => onDestinationSelected(i),
      ),
    );

    return Material(
      color: tokens.bgSurface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.borderSubtle)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 72,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < half; i++) item(i),
                if (onScanPressed != null)
                  Expanded(
                    child: Center(
                      child: _ScanButton(
                        label: scanLabel,
                        onPressed: onScanPressed!,
                      ),
                    ),
                  ),
                for (var i = half; i < destinations.length; i++) item(i),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final AdaptiveDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final color = selected ? tokens.brandPrimary : tokens.textSecondary;
    return Semantics(
      selected: selected,
      button: true,
      label: destination.label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 36,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            StrokeIcon(destination.iconPath, color: color),
            const SizedBox(height: 4),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScanButton extends StatelessWidget {
  const _ScanButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          key: const ValueKey('scanit-scan-button'),
          color: tokens.brandPrimary,
          elevation: 6,
          shadowColor: tokens.brandPrimary.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: 56,
              child: Center(
                child: StrokeIcon(
                  ScanItIcons.scan,
                  size: 28,
                  strokeWidth: 2,
                  color: tokens.onBrandPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
