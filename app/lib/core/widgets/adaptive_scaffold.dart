import 'package:flutter/material.dart';

import '../theme/scanit_tokens.dart';

/// Destination descriptor for [AdaptiveScaffold].
@immutable
class AdaptiveDestination {
  const AdaptiveDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.route,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String route;
}

/// Responsive navigation shell:
/// - `< 600dp` (compact phone): bottom [NavigationBar]
/// - `>= 600dp` (tablet): start-edge [NavigationRail]
class AdaptiveScaffold extends StatelessWidget {
  const AdaptiveScaffold({
    super.key,
    required this.selectedIndex,
    required this.destinations,
    required this.onDestinationSelected,
    required this.body,
    this.floatingActionButton,
  });

  final int selectedIndex;
  final List<AdaptiveDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final Widget body;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= ScanItTokens.tabletMediumMin;

    if (useRail) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              minWidth: ScanItTokens.navRailWidth,
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              labelType: NavigationRailLabelType.all,
              leading: floatingActionButton != null
                  ? Padding(
                      padding: const EdgeInsets.only(
                        top: ScanItTokens.spaceMd,
                        bottom: ScanItTokens.spaceLg,
                      ),
                      child: floatingActionButton,
                    )
                  : null,
              destinations: destinations
                  .map(
                    (d) => NavigationRailDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.selectedIcon),
                      label: Text(d.label),
                    ),
                  )
                  .toList(growable: false),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: body,
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: onDestinationSelected,
        destinations: destinations
            .map(
              (d) => NavigationDestination(
                icon: Icon(d.icon),
                selectedIcon: Icon(d.selectedIcon),
                label: d.label,
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}
