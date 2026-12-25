import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/theme/scanit_theme.dart';
import 'package:scanit/features/viewer/document_viewer_screen.dart';
import 'package:scanit/features/viewer/office_model.dart';
import 'package:scanit/features/viewer/office_parser.dart';

import 'office_fixtures.dart';

void main() {
  testWidgets('landscape phone hides the bars until the page is tapped', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 380);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final doc = OfficeParser.parse(buildDocx(), OfficeFormat.docx);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ScanItTheme.light(),
          home: DocumentViewerScreen(preloaded: doc, preloadedTitle: 'Report'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Report'), findsNothing);
    expect(find.text('Page 1 of 2'), findsNothing);

    await tester.tapAt(const Offset(400, 200));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('Report'), findsOneWidget);
    expect(find.text('Page 1 of 2'), findsOneWidget);
  });

  test('slides include the artwork drawn by their layout', () {
    const ns =
        'xmlns:a="a" xmlns:p="p" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
    const rels =
        'xmlns="http://schemas.openxmlformats.org/package/2006/relationships"';
    final bytes = zipOf({
      'ppt/presentation.xml': '<p:presentation $ns/>',
      'ppt/slides/slide1.xml':
          '<p:sld $ns><p:cSld><p:spTree/></p:cSld></p:sld>',
      'ppt/slides/_rels/slide1.xml.rels':
          '<Relationships $rels><Relationship Id="rId1" '
          'Type="x/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>'
          '</Relationships>',
      'ppt/slideLayouts/slideLayout1.xml':
          '<p:sldLayout $ns><p:cSld>'
          '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="000000"/></a:solidFill>'
          '</p:bgPr></p:bg><p:spTree><p:sp><p:spPr><a:xfrm>'
          '<a:off x="0" y="0"/><a:ext cx="12192000" cy="6858000"/></a:xfrm>'
          '<a:solidFill><a:srgbClr val="FFFFFF"><a:alpha val="95000"/>'
          '</a:srgbClr></a:solidFill></p:spPr></p:sp></p:spTree></p:cSld>'
          '</p:sldLayout>',
    });
    final slide = OfficeParser.parse(bytes, OfficeFormat.pptx).slides.single;
    expect(slide.background, 0xFF000000);
    expect(slide.shapes.single.fill, 0xF2FFFFFF);
  });
}
