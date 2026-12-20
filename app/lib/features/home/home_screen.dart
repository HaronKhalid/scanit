import 'package:flutter/material.dart';

import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../../l10n/app_localizations.dart';

/// Home tab (v1.1). Placeholder until the Home milestone lands.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ScanItTokens.gutterPhone,
          ),
          child: PageHeader(title: AppLocalizations.of(context).appTitle),
        ),
      ),
    );
  }
}
