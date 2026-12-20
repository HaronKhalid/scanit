import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import 'tools_routes.dart';

/// One entry on the Tools tab.
class ToolEntry {
  const ToolEntry(this.label, this.icon, this.route, {this.keywords = ''});

  final String label;
  final String icon;
  final String route;
  final String keywords;

  bool matches(String query) {
    final q = query.toLowerCase();
    return label.toLowerCase().contains(q) || keywords.contains(q);
  }
}

class ToolSection {
  const ToolSection(this.title, this.tint, this.ink, this.tools);

  final String title;
  final Color tint;
  final Color ink;
  final List<ToolEntry> tools;
}

const String _doc =
    'M14 3H6a1 1 0 0 0-1 1v16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V8zM14 3v5h5';

/// Sections and tools, following the v1.1 Tools design.
const List<ToolSection> kToolSections = [
  ToolSection('Scan', ScanItTokens.toolScanTint, ScanItTokens.toolScanInk, [
    ToolEntry(
      'ID card',
      'M3 6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM7 10a2 2 0 1 0 4 0 2 2 0 1 0-4 0M6 16c.6-1.4 1.7-2.2 3-2.2s2.4.8 3 2.2M15 10h3M15 14h3',
      '/scanner?mode=idCard',
      keywords: 'identity cnic front back',
    ),
    ToolEntry(
      'Book',
      'M12 6c-2-1.5-5-2-8-1.5v14c3-.5 6 0 8 1.5 2-1.5 5-2 8-1.5v-14c-3-.5-6 0-8 1.5zM12 6v14',
      '/scanner?mode=book',
      keywords: 'pages spread',
    ),
    ToolEntry(
      'QR code',
      'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 18h2v2h-2zM14 19h2M19 14h1',
      '/scanner?mode=qr',
      keywords: 'barcode link',
    ),
    ToolEntry(
      'Whiteboard',
      'M3 4h18v12H3zM12 16v4M8 20h8M7 12l3-3 2 2 4-4',
      '/scanner?mode=whiteboard',
      keywords: 'board notes',
    ),
    ToolEntry(
      'Passport photo',
      'M5 3h14v18H5zM9.5 9a2.5 2.5 0 1 0 5 0 2.5 2.5 0 1 0-5 0M8 17c.8-2 2.2-3 4-3s3.2 1 4 3',
      '/scanner?mode=passport',
      keywords: 'portrait visa',
    ),
  ]),
  ToolSection(
    'Convert',
    ScanItTokens.toolConvertTint,
    ScanItTokens.toolConvertInk,
    [
      ToolEntry(
        'PDF to Word',
        '${_doc}M8 12l1.5 5 1.5-3.5 1.5 3.5L14 12',
        ToolsRoutes.pdfToWord,
        keywords: 'docx convert',
      ),
      ToolEntry(
        'Image to PDF',
        'M4 5h16v14H4zM4 15l4-4 4 4 3-3 5 5M14 9a1.5 1.5 0 1 0 3 0 1.5 1.5 0 1 0-3 0',
        ToolsRoutes.imageToPdf,
        keywords: 'photo jpg png convert',
      ),
      ToolEntry(
        'PDF to JPG',
        '${_doc}M8 17l3-3 2 2 3-3',
        ToolsRoutes.pdfToImage,
        keywords: 'image png photo convert',
      ),
      ToolEntry(
        'Word to PDF',
        '${_doc}M9 13h6M9 17h4',
        '${ToolsRoutes.officeToPdf}?kind=word',
        keywords: 'docx doc convert',
      ),
      ToolEntry(
        'Excel to PDF',
        'M4 4h16v16H4zM4 10h16M4 15h16M10 4v16',
        '${ToolsRoutes.officeToPdf}?kind=excel',
        keywords: 'xlsx xls spreadsheet sheet convert',
      ),
      ToolEntry(
        'PowerPoint to PDF',
        'M4 5h16v11H4zM12 16v4M8 20h8M8 9h5M8 12h3',
        '${ToolsRoutes.officeToPdf}?kind=powerpoint',
        keywords: 'pptx ppt slides presentation convert',
      ),
    ],
  ),
  ToolSection('Edit PDF', ScanItTokens.toolEditTint, ScanItTokens.toolEditInk, [
    ToolEntry(
      'Merge',
      'M8 4H5v16h3M16 4h3v16h-3M9 12h6M12 9l3 3-3 3',
      ToolsRoutes.merge,
      keywords: 'combine join',
    ),
    ToolEntry(
      'Split',
      'M4 4h6v16H4zM14 4h6v16h-6z',
      ToolsRoutes.split,
      keywords: 'extract pages separate',
    ),
    ToolEntry(
      'Compress',
      'M12 3v6M9 6l3 3 3-3M12 21v-6M9 18l3-3 3 3M4 12h16',
      ToolsRoutes.compress,
      keywords: 'reduce size smaller',
    ),
    ToolEntry(
      'Reorder pages',
      'M8 4v16M4 8l4-4 4 4M16 20V4M12 16l4 4 4-4',
      ToolsRoutes.reorder,
      keywords: 'rotate delete organize',
    ),
    ToolEntry(
      'Watermark',
      'M12 3s6 6.5 6 11a6 6 0 0 1-12 0c0-4.5 6-11 6-11z',
      ToolsRoutes.watermark,
      keywords: 'stamp confidential',
    ),
    ToolEntry(
      'Protect',
      'M6 11h12v10H6zM8 11V7a4 4 0 0 1 8 0v4M12 15v2',
      ToolsRoutes.protect,
      keywords: 'password lock encrypt',
    ),
    ToolEntry(
      'Sign',
      'M3 16c2-6 4-9 6-9 3 0-3 9 0 9 2 0 3-4 5-4 1 0 1 2 3 2M3 20h18',
      ToolsRoutes.sign,
      keywords: 'signature initials',
    ),
    ToolEntry(
      'Extract text',
      'M4 7V5a1 1 0 0 1 1-1h2M17 4h2a1 1 0 0 1 1 1v2M20 17v2a1 1 0 0 1-1 1h-2M7 20H5a1 1 0 0 1-1-1v-2M8 9h8M12 9v7',
      ToolsRoutes.extractText,
      keywords: 'ocr copy urdu english',
    ),
  ]),
  ToolSection('Read', ScanItTokens.toolReadTint, ScanItTokens.toolReadInk, [
    ToolEntry(
      'Open document',
      'M4 6a2 2 0 0 1 2-2h4l2 2h6a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2zM10 13h6M13 10l3 3-3 3',
      ToolsRoutes.openFile,
      keywords: 'view read pdf word docx pptx xlsx excel powerpoint file',
    ),
    ToolEntry(
      'Word & text',
      '${_doc}M8 12h8M8 16h6',
      ToolsRoutes.openFile,
      keywords: 'docx doc txt rtf view read',
    ),
    ToolEntry(
      'Slides & sheets',
      'M4 4h16v16H4zM4 10h16M10 4v16',
      ToolsRoutes.openFile,
      keywords: 'pptx xlsx csv view read presentation',
    ),
  ]),
];

/// Tools tab (v1.1).
class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key});

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final sections = [
      for (final s in kToolSections)
        ToolSection(s.title, s.tint, s.ink, [
          for (final t in s.tools)
            if (_query.isEmpty || t.matches(_query)) t,
        ]),
    ].where((s) => s.tools.isNotEmpty).toList();
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 600;
            final columns = constraints.maxWidth >= 900 ? 5 : (wide ? 4 : 3);
            final gutter = wide
                ? ScanItTokens.gutterPhone * 1.5
                : ScanItTokens.gutterPhone;
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  sliver: SliverList.list(
                    children: [
                      const PageHeader(title: 'Tools'),
                      ScanItSearchField(
                        key: const ValueKey('tools-search'),
                        hint: 'Search tools',
                        onChanged: (v) => setState(() => _query = v.trim()),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
                if (sections.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Text(
                        'No tools match "$_query".',
                        style: TextStyle(color: tokens.textSecondary),
                      ),
                    ),
                  ),
                for (final section in sections) ...[
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 10),
                    sliver: SliverToBoxAdapter(
                      child: SectionLabel(section.title),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        mainAxisExtent: 132,
                      ),
                      itemCount: section.tools.length,
                      itemBuilder: (context, i) {
                        final tool = section.tools[i];
                        return ToolTile(
                          key: ValueKey('tool-${tool.label}'),
                          label: tool.label,
                          iconPath: tool.icon,
                          tint: section.tint,
                          ink: section.ink,
                          onTap: () => context.push(tool.route),
                        );
                      },
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 120)),
              ],
            );
          },
        ),
      ),
    );
  }
}
