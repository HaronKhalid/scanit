import 'package:flutter/material.dart';

import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';

/// Tools tab (v1.1). Placeholder until the Tools milestone lands.
class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: ScanItTokens.gutterPhone),
          child: PageHeader(title: 'Tools'),
        ),
      ),
    );
  }
}
