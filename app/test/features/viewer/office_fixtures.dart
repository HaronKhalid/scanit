import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Builds small in-memory Office packages for tests.
Uint8List zipOf(Map<String, Object> files) {
  final archive = Archive();
  files.forEach((name, content) {
    final bytes = content is String
        ? utf8.encode(content)
        : content as List<int>;
    archive.addFile(ArchiveFile.bytes(name, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _w =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

/// 1x1 transparent PNG.
final Uint8List tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Uint8List buildDocx() => zipOf({
  '[Content_Types].xml': '<Types/>',
  'word/document.xml':
      '''<?xml version="1.0" encoding="UTF-8"?>
<w:document $_w><w:body>
  <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Quarterly report</w:t></w:r></w:p>
  <w:p><w:r><w:rPr><w:b/></w:rPr><w:t xml:space="preserve">Bold start </w:t></w:r><w:r><w:rPr><w:i/><w:color w:val="FF0000"/><w:sz w:val="28"/></w:rPr><w:t>red italic</w:t></w:r></w:p>
  <w:p><w:pPr><w:jc w:val="center"/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>First item</w:t></w:r></w:p>
  <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>Second item</w:t></w:r></w:p>
  <w:tbl>
    <w:tr><w:tc><w:p><w:r><w:t>Name</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Score</w:t></w:r></w:p></w:tc></w:tr>
    <w:tr><w:tc><w:tcPr><w:gridSpan w:val="2"/></w:tcPr><w:p><w:r><w:t>Merged cell</w:t></w:r></w:p></w:tc></w:tr>
  </w:tbl>
  <w:p><w:r><w:br w:type="page"/></w:r></w:p>
  <w:p><w:hyperlink r:id="rIdLink"><w:r><w:t>A link</w:t></w:r></w:hyperlink></w:p>
  <w:p><w:r><w:drawing><wp:inline xmlns:wp="wp"><wp:extent cx="1270000" cy="635000"/><a:graphic xmlns:a="a"><a:graphicData><pic:pic xmlns:pic="pic"><pic:blipFill><a:blip r:embed="rIdImg"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
  <w:p><w:r><w:t>اردو متن</w:t></w:r></w:p>
</w:body></w:document>''',
  'word/styles.xml': '''<w:styles $_w>
  <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/></w:style>
</w:styles>''',
  'word/numbering.xml': '''<w:numbering $_w>
  <w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/></w:lvl></w:abstractNum>
  <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
</w:numbering>''',
  'word/_rels/document.xml.rels': '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdImg" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1.png"/>
  <Relationship Id="rIdLink" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="https://example.com" TargetMode="External"/>
</Relationships>''',
  'word/media/image1.png': tinyPng,
});

const _p =
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

String _slide(String title, String body, {bool withPic = false}) =>
    '''<p:sld $_p><p:cSld>
  <p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFF0E0"/></a:solidFill></p:bgPr></p:bg>
  <p:spTree>
    <p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:spPr/>
      <p:txBody><a:bodyPr/><a:p><a:r><a:rPr sz="4000" b="1"/><a:t>$title</a:t></a:r></a:p></p:txBody></p:sp>
    <p:sp><p:nvSpPr><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="635000" y="1905000"/><a:ext cx="6350000" cy="2540000"/></a:xfrm><a:solidFill><a:srgbClr val="2350E6"/></a:solidFill></p:spPr>
      <p:txBody><a:bodyPr/><a:p><a:pPr algn="ctr"/><a:r><a:rPr sz="2000"><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:rPr><a:t>$body</a:t></a:r></a:p></p:txBody></p:sp>
    ${withPic ? '<p:pic><p:blipFill><a:blip r:embed="rIdPic"/></p:blipFill><p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1270000" cy="1270000"/></a:xfrm></p:spPr></p:pic>' : ''}
  </p:spTree></p:cSld></p:sld>''';

Uint8List buildPptx() => zipOf({
  'ppt/presentation.xml': '''<p:presentation $_p>
  <p:sldIdLst><p:sldId id="257" r:id="rId3"/><p:sldId id="256" r:id="rId2"/></p:sldIdLst>
  <p:sldSz cx="12192000" cy="6858000"/>
</p:presentation>''',
  'ppt/_rels/presentation.xml.rels': '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>
  <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide2.xml"/>
  <Relationship Id="rIdL" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="slideLayouts/slideLayout1.xml"/>
</Relationships>''',
  'ppt/slides/slide1.xml': _slide('Second title', 'Second body'),
  'ppt/slides/slide2.xml': _slide(
    'Opening title',
    'Hello slides',
    withPic: true,
  ),
  'ppt/slides/_rels/slide2.xml.rels': '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdPic" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>
  <Relationship Id="rIdLay" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
</Relationships>''',
  'ppt/slideLayouts/slideLayout1.xml': '''<p:sldLayout $_p><p:cSld><p:spTree>
  <p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="635000" y="317500"/><a:ext cx="10922000" cy="1270000"/></a:xfrm></p:spPr></p:sp>
</p:spTree></p:cSld></p:sldLayout>''',
  'ppt/media/image1.png': tinyPng,
});

const _s =
    'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

Uint8List buildXlsx() => zipOf({
  'xl/workbook.xml': '''<workbook $_s><sheets>
  <sheet name="Budget" sheetId="1" r:id="rId1"/>
  <sheet name="Notes" sheetId="2" r:id="rId2"/>
  <sheet name="Hidden" sheetId="3" state="hidden" r:id="rId3"/>
</sheets></workbook>''',
  'xl/_rels/workbook.xml.rels': '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="rId2" Type="worksheet" Target="/xl/worksheets/sheet2.xml"/>
  <Relationship Id="rId3" Type="worksheet" Target="worksheets/sheet3.xml"/>
</Relationships>''',
  'xl/sharedStrings.xml':
      '''<sst $_s><si><t>Item</t></si><si><t>Cost</t></si><si><r><t>Rent</t></r><r><t xml:space="preserve"> (May)</t></r></si></sst>''',
  'xl/styles.xml':
      '''<styleSheet $_s><cellXfs count="3"><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="10"/></cellXfs></styleSheet>''',
  'xl/worksheets/sheet1.xml': '''<worksheet $_s>
  <sheetViews><sheetView><pane ySplit="1" state="frozen"/></sheetView></sheetViews>
  <cols><col min="1" max="1" width="20"/></cols>
  <sheetData>
    <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="inlineStr"><is><t>Due</t></is></c></row>
    <row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>1250.5</v></c><c r="C2" s="1"><v>45292</v></c><c r="D2" s="2"><v>0.125</v></c></row>
    <row r="4"><c r="A4" t="b"><v>1</v></c><c r="B4" t="str"><v>formula text</v></c></row>
  </sheetData>
  <mergeCells><mergeCell ref="A4:B4"/></mergeCells>
</worksheet>''',
  'xl/worksheets/sheet2.xml':
      '''<worksheet $_s><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Second sheet</t></is></c></row></sheetData></worksheet>''',
  'xl/worksheets/sheet3.xml': '''<worksheet $_s><sheetData/></worksheet>''',
});

Uint8List buildOdt() => zipOf({
  'mimetype': 'application/vnd.oasis.opendocument.text',
  'content.xml': '''<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0">
<office:body><office:text>
  <text:h text:outline-level="1">Open title</text:h>
  <text:p>Plain<text:s text:c="2"/>paragraph</text:p>
  <text:list><text:list-item><text:p>List entry</text:p></text:list-item></text:list>
  <table:table table:name="T"><table:table-row><table:table-cell><text:p>a</text:p></table:table-cell><table:table-cell table:number-columns-repeated="2"><text:p>b</text:p></table:table-cell></table:table-row></table:table>
</office:text></office:body></office:document-content>''',
});
