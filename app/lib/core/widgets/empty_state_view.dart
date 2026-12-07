import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/scanit_tokens.dart';

/// Centered empty-state placeholder with brand SVG mark and primary action.
class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    super.key,
    required this.title,
    required this.subtitle,
    this.primaryLabel,
    this.onPrimaryPressed,
    this.secondaryLabel,
    this.onSecondaryPressed,
  });

  final String title;
  final String subtitle;
  final String? primaryLabel;
  final VoidCallback? onPrimaryPressed;
  final String? secondaryLabel;
  final VoidCallback? onSecondaryPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(ScanItTokens.spaceXxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: title,
                child: SvgPicture.asset(
                  'assets/icons/scanit_mark.svg',
                  width: 80,
                  height: 80,
                ),
              ),
              const SizedBox(height: ScanItTokens.spaceLg),
              Text(
                title,
                style: textTheme.headlineMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: ScanItTokens.spaceSm),
              Text(
                subtitle,
                style: textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              if (primaryLabel != null && onPrimaryPressed != null) ...[
                const SizedBox(height: ScanItTokens.spaceXxl),
                FilledButton.icon(
                  onPressed: onPrimaryPressed,
                  icon: const Icon(Icons.document_scanner_outlined),
                  label: Text(primaryLabel!),
                ),
              ],
              if (secondaryLabel != null && onSecondaryPressed != null) ...[
                const SizedBox(height: ScanItTokens.spaceSm),
                OutlinedButton(
                  onPressed: onSecondaryPressed,
                  child: Text(secondaryLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
