import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/settings_repository.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../l10n/app_localizations.dart';
import 'ocr_service.dart';
import 'widgets/ocr_text_sheet.dart';

enum _OcrPaneMode { text, overlay }

/// Screen 5: Offline English & Urdu OCR Editor with visual word-box overlay,
/// automatic Urdu RTL typography, clipboard copy, index save, and export hooks.
class OcrScreen extends ConsumerStatefulWidget {
  const OcrScreen({
    super.key,
    required this.documentId,
    this.initialPageId,
    this.onExportPdf,
    this.onExportDocx,
    this.onShareText,
  });

  final String documentId;
  final String? initialPageId;
  final void Function(ScanDocument document, List<ScanPage> pages)? onExportPdf;
  final void Function(ScanDocument document, List<ScanPage> pages)?
  onExportDocx;
  final Future<void> Function(String title, String text)? onShareText;

  @override
  ConsumerState<OcrScreen> createState() => _OcrScreenState();
}

class _OcrScreenState extends ConsumerState<OcrScreen> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _editorFocusNode = FocusNode();

  ScanDocument? _document;
  List<ScanPage> _pages = const <ScanPage>[];
  final Map<String, OcrPageResult> _ocrResults = <String, OcrPageResult>{};
  final Map<String, File?> _resolvedImages = <String, File?>{};

  int _currentPageIndex = 0;
  OcrLanguage _selectedLanguage = OcrLanguage.eng;
  _OcrPaneMode _paneMode = _OcrPaneMode.text;
  int? _selectedWordIndex;

  bool _isLoading = true;
  bool _isRunningOcr = false;
  bool _hasUnsavedChanges = false;
  String _persistedTextForCurrentPage = '';
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedLanguage = ref.read(appSettingsProvider).defaultOcrLanguage;
    _textController.addListener(_onEditorTextChanged);
    unawaited(_loadDocument());
  }

  @override
  void dispose() {
    _textController.removeListener(_onEditorTextChanged);
    _textController.dispose();
    _editorFocusNode.dispose();
    super.dispose();
  }

  void _onEditorTextChanged() {
    final dirty = _textController.text != _persistedTextForCurrentPage;
    if (dirty != _hasUnsavedChanges) {
      setState(() {
        _hasUnsavedChanges = dirty;
      });
    }
  }

  Future<void> _loadDocument() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final repo = ref.read(libraryRepositoryProvider);
      final coordinator = ref.read(ocrCoordinatorProvider);

      final doc = await repo.getDocument(widget.documentId);
      final pages = doc == null
          ? const <ScanPage>[]
          : await repo.getPagesForDocument(doc.id);

      final results = <String, OcrPageResult>{};
      final images = <String, File?>{};
      for (final page in pages) {
        final loadedResult = await coordinator.loadPageOcrResult(page);
        if (loadedResult != null) {
          results[page.id] = loadedResult;
        }
        images[page.id] = await coordinator.resolvePageImageFile(page);
      }

      var initialIdx = 0;
      if (widget.initialPageId != null) {
        final foundIdx = pages.indexWhere((p) => p.id == widget.initialPageId);
        if (foundIdx >= 0) {
          initialIdx = foundIdx;
        }
      }

      if (!mounted) return;
      setState(() {
        _document = doc;
        _pages = pages;
        _ocrResults
          ..clear()
          ..addAll(results);
        _resolvedImages
          ..clear()
          ..addAll(images);
        _currentPageIndex = initialIdx;
        _isLoading = false;
      });
      _syncEditorToCurrentPage();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  void _syncEditorToCurrentPage() {
    if (_pages.isEmpty) {
      _persistedTextForCurrentPage = '';
      _textController.text = '';
      _selectedWordIndex = null;
      _hasUnsavedChanges = false;
      return;
    }

    final page = _pages[_currentPageIndex];
    final result = _ocrResults[page.id];
    final text = result?.fullText ?? page.ocrPlainText;
    _persistedTextForCurrentPage = text;
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _selectedWordIndex = null;
    _hasUnsavedChanges = false;
    if (result != null) {
      _selectedLanguage = result.language;
    } else if (containsArabicOrUrdu(text)) {
      _selectedLanguage = OcrLanguage.urd;
    }
  }

  ScanPage? get _currentPage =>
      _pages.isEmpty ? null : _pages[_currentPageIndex];

  OcrPageResult? get _currentOcrResult {
    final page = _currentPage;
    if (page == null) return null;
    return _ocrResults[page.id];
  }

  Future<void> _runOcr() async {
    final page = _currentPage;
    if (page == null || _isRunningOcr) return;

    setState(() {
      _isRunningOcr = true;
      _errorMessage = null;
    });

    try {
      final outcome = await ref
          .read(ocrCoordinatorProvider)
          .recognizePage(page: page, language: _selectedLanguage);
      if (!mounted) return;

      final updatedPages = List<ScanPage>.from(_pages);
      updatedPages[_currentPageIndex] = outcome.page;
      final refreshedDoc = await ref
          .read(libraryRepositoryProvider)
          .getDocument(widget.documentId);
      if (!mounted) return;

      setState(() {
        _document = refreshedDoc ?? _document;
        _pages = updatedPages;
        _ocrResults[outcome.page.id] = outcome.result;
        _persistedTextForCurrentPage = outcome.result.fullText;
        _textController.text = outcome.result.fullText;
        _selectedWordIndex = null;
        _hasUnsavedChanges = false;
        _isRunningOcr = false;
      });
    } on OcrException catch (e) {
      if (!mounted) return;
      setState(() {
        _isRunningOcr = false;
        _errorMessage = e.message;
      });
      _showSnackBar(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRunningOcr = false;
        _errorMessage = e.toString();
      });
      _showSnackBar('OCR failed: $e');
    }
  }

  Future<void> _saveText() async {
    final page = _currentPage;
    if (page == null || _isRunningOcr) return;

    try {
      final outcome = await ref
          .read(ocrCoordinatorProvider)
          .saveEditedText(
            page: page,
            editedText: _textController.text,
            language: _selectedLanguage,
          );
      if (!mounted) return;
      final updatedPages = List<ScanPage>.from(_pages);
      updatedPages[_currentPageIndex] = outcome.page;
      final refreshedDoc = await ref
          .read(libraryRepositoryProvider)
          .getDocument(widget.documentId);
      if (!mounted) return;

      setState(() {
        _document = refreshedDoc ?? _document;
        _pages = updatedPages;
        _ocrResults[outcome.page.id] = outcome.result;
        _persistedTextForCurrentPage = outcome.result.fullText;
        _hasUnsavedChanges = false;
      });
      _showSnackBar('OCR text saved to document index');
    } catch (e) {
      if (!mounted) return;
      _showSnackBar('Failed to save OCR text: $e');
    }
  }

  Future<void> _copyText() async {
    final text = _textController.text;
    if (text.isEmpty) {
      _showSnackBar('No text to copy');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _showSnackBar('Copied OCR text to clipboard');
  }

  Future<void> _shareText() async {
    final text = _textController.text.trim();
    if (text.isEmpty) {
      _showSnackBar('No OCR text available to share');
      return;
    }
    final title = _document?.title ?? 'ScanIt OCR';
    if (widget.onShareText != null) {
      await widget.onShareText!(title, text);
      return;
    }
    await SharePlus.instance.share(ShareParams(text: text, subject: title));
  }

  void _selectWordBox(int index, OcrWordBox word, {required bool isTablet}) {
    setState(() {
      _selectedWordIndex = index;
    });

    final fullText = _textController.text;
    if (fullText.isNotEmpty && word.text.isNotEmpty) {
      final totalWords = _currentOcrResult?.words.length ?? 1;
      final approxOffset = ((index / totalWords) * fullText.length)
          .round()
          .clamp(0, fullText.length);
      var matchOffset = fullText.indexOf(word.text, approxOffset);
      if (matchOffset < 0) {
        matchOffset = fullText.indexOf(word.text);
      }
      if (matchOffset >= 0) {
        _textController.selection = TextSelection(
          baseOffset: matchOffset,
          extentOffset: matchOffset + word.text.length,
        );
      }
    }

    if (isTablet) {
      _editorFocusNode.requestFocus();
    }
  }

  void _changePage(int nextIndex) {
    if (nextIndex < 0 || nextIndex >= _pages.length) return;
    setState(() {
      _currentPageIndex = nextIndex;
      _syncEditorToCurrentPage();
    });
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.scanItTokens;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isTablet = screenWidth >= ScanItTokens.tabletMediumMin;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n.screenOcrTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          Semantics(
            button: true,
            label: l10n.actionCopy,
            child: IconButton(
              key: const ValueKey('ocr_copy_appbar_button'),
              icon: const Icon(Icons.copy_outlined),
              tooltip: l10n.actionCopy,
              onPressed: _pages.isEmpty ? null : _copyText,
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(
              end: ScanItTokens.spaceSm,
            ),
            child: Semantics(
              button: true,
              label: l10n.actionSave,
              child: TextButton(
                key: const ValueKey('ocr_save_appbar_button'),
                onPressed: (_pages.isEmpty || _isRunningOcr) ? null : _saveText,
                child: Text(l10n.actionSave),
              ),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _document == null || _pages.isEmpty
          ? EmptyStateView(
              title: l10n.screenOcrTitle,
              subtitle: _errorMessage ?? 'No pages found for this document.',
            )
          : Column(
              children: [
                _buildToolbar(context, l10n, tokens, isTablet),
                if (_isRunningOcr) const LinearProgressIndicator(minHeight: 3),
                if (_errorMessage != null)
                  MaterialBanner(
                    content: Text(_errorMessage!),
                    backgroundColor: tokens.statusDangerContainer,
                    actions: [
                      TextButton(
                        onPressed: () => setState(() => _errorMessage = null),
                        child: Text(l10n.actionCancel),
                      ),
                    ],
                  ),
                Expanded(
                  child: isTablet
                      ? _buildTabletBody(context)
                      : _buildPhoneBody(context),
                ),
              ],
            ),
    );
  }

  Widget _buildToolbar(
    BuildContext context,
    AppLocalizations l10n,
    ScanItTokens tokens,
    bool isTablet,
  ) {
    final currentPage = _currentPage;
    final hasImage =
        currentPage != null && _resolvedImages[currentPage.id] != null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: ScanItTokens.spaceLg,
        vertical: ScanItTokens.spaceSm,
      ),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: ScanItTokens.spaceSm,
            runSpacing: ScanItTokens.spaceSm,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _LanguageSelector(
                selectedLanguage: _selectedLanguage,
                enabled: !_isRunningOcr,
                onChanged: (lang) {
                  setState(() {
                    _selectedLanguage = lang;
                  });
                },
              ),
              Semantics(
                button: true,
                label: l10n.actionRunOcr,
                child: FilledButton.icon(
                  key: const ValueKey('ocr_run_button'),
                  onPressed: (_isRunningOcr || !hasImage) ? null : _runOcr,
                  icon: _isRunningOcr
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: tokens.onBrandPrimary,
                          ),
                        )
                      : const Icon(Icons.document_scanner_outlined, size: 18),
                  label: Text(l10n.actionRunOcr),
                ),
              ),
            ],
          ),
          if (_pages.length > 1 || !isTablet) ...[
            const SizedBox(height: ScanItTokens.spaceSm),
            Wrap(
              spacing: ScanItTokens.spaceSm,
              runSpacing: ScanItTokens.spaceSm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!isTablet)
                  SegmentedButton<_OcrPaneMode>(
                    key: const ValueKey('ocr_view_mode_switcher'),
                    segments: const [
                      ButtonSegment<_OcrPaneMode>(
                        value: _OcrPaneMode.text,
                        icon: Icon(Icons.edit_note_outlined, size: 18),
                        label: Text('Editable Text'),
                      ),
                      ButtonSegment<_OcrPaneMode>(
                        value: _OcrPaneMode.overlay,
                        icon: Icon(Icons.grid_on_outlined, size: 18),
                        label: Text('Word Boxes'),
                      ),
                    ],
                    selected: {_paneMode},
                    onSelectionChanged: (selection) {
                      setState(() {
                        _paneMode = selection.first;
                      });
                    },
                  ),
                if (_pages.length > 1)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const ValueKey('ocr_prev_page_button'),
                        onPressed: _currentPageIndex > 0
                            ? () => _changePage(_currentPageIndex - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                        tooltip: 'Previous page',
                      ),
                      Text(
                        l10n.pageIndicator(
                          _currentPageIndex + 1,
                          _pages.length,
                        ),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      IconButton(
                        key: const ValueKey('ocr_next_page_button'),
                        onPressed: _currentPageIndex < _pages.length - 1
                            ? () => _changePage(_currentPageIndex + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                        tooltip: 'Next page',
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTabletBody(BuildContext context) {
    return Row(
      children: [
        Expanded(flex: 5, child: _buildOverlayPane(context, isTablet: true)),
        const VerticalDivider(width: 1),
        Expanded(flex: 5, child: _buildTextPane()),
      ],
    );
  }

  Widget _buildPhoneBody(BuildContext context) {
    if (_paneMode == _OcrPaneMode.overlay) {
      return _buildOverlayPane(context, isTablet: false);
    }
    return _buildTextPane();
  }

  Widget _buildTextPane() {
    final ocrResult = _currentOcrResult;
    final words = ocrResult?.words ?? const <OcrWordBox>[];
    final selectedWord =
        (_selectedWordIndex != null && _selectedWordIndex! < words.length)
        ? words[_selectedWordIndex!]
        : null;

    final doc = _document;
    return OcrTextSheet(
      controller: _textController,
      focusNode: _editorFocusNode,
      language: _selectedLanguage,
      ocrResult: ocrResult,
      isRunning: _isRunningOcr,
      hasUnsavedChanges: _hasUnsavedChanges,
      selectedWord: selectedWord,
      onSave: _saveText,
      onCopy: _copyText,
      onShare: _shareText,
      onExportPdf: (widget.onExportPdf != null && doc != null)
          ? () => widget.onExportPdf!(doc, _pages)
          : null,
      onExportDocx: (widget.onExportDocx != null && doc != null)
          ? () => widget.onExportDocx!(doc, _pages)
          : null,
    );
  }

  Widget _buildOverlayPane(BuildContext context, {required bool isTablet}) {
    final page = _currentPage!;
    final imageFile = _resolvedImages[page.id];
    final ocrResult = _currentOcrResult;
    final words = ocrResult?.words ?? const <OcrWordBox>[];
    final tokens = context.scanItTokens;
    final selectedWord =
        (_selectedWordIndex != null && _selectedWordIndex! < words.length)
        ? words[_selectedWordIndex!]
        : null;

    if (imageFile == null) {
      return const EmptyStateView(
        title: 'Page image unavailable',
        subtitle: 'Rasterize or enhance this page before running offline OCR.',
      );
    }

    final aspectRatio = (page.width > 0 && page.height > 0)
        ? page.width / page.height
        : 0.75;

    return Column(
      children: [
        Expanded(
          child: Container(
            color: tokens.bgSurfaceSunken,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(ScanItTokens.spaceLg),
            child: InteractiveViewer(
              minScale: 1.0,
              maxScale: 5.0,
              child: AspectRatio(
                aspectRatio: aspectRatio,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final boxW = constraints.maxWidth;
                    final boxH = constraints.maxHeight;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.file(
                          imageFile,
                          fit: BoxFit.fill,
                          errorBuilder: (_, _, _) => Container(
                            color: tokens.bgSurface,
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.image_outlined,
                              size: 48,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                        for (var i = 0; i < words.length; i++)
                          _WordBoxOverlayTile(
                            key: ValueKey('ocr_word_box_$i'),
                            word: words[i],
                            isSelected: _selectedWordIndex == i,
                            canvasWidth: boxW,
                            canvasHeight: boxH,
                            onTap: () =>
                                _selectWordBox(i, words[i], isTablet: isTablet),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        if (!isTablet && selectedWord != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: ScanItTokens.spaceLg,
              vertical: ScanItTokens.spaceSm,
            ),
            decoration: BoxDecoration(
              color: tokens.bgSurface,
              border: Border(top: BorderSide(color: tokens.borderSubtle)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${selectedWord.text} (${selectedWord.confidence.round()}%)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                const SizedBox(width: ScanItTokens.spaceSm),
                TextButton.icon(
                  key: const ValueKey('ocr_focus_word_in_editor_button'),
                  onPressed: () {
                    setState(() {
                      _paneMode = _OcrPaneMode.text;
                    });
                    _editorFocusNode.requestFocus();
                  },
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit in Text'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _LanguageSelector extends StatelessWidget {
  const _LanguageSelector({
    required this.selectedLanguage,
    required this.enabled,
    required this.onChanged,
  });

  final OcrLanguage selectedLanguage;
  final bool enabled;
  final ValueChanged<OcrLanguage> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SegmentedButton<OcrLanguage>(
      key: const ValueKey('ocr_language_selector'),
      showSelectedIcon: false,
      segments: [
        ButtonSegment<OcrLanguage>(
          value: OcrLanguage.eng,
          label: Semantics(
            label: l10n.ocrLanguageEnglish,
            child: const Text('EN'),
          ),
        ),
        ButtonSegment<OcrLanguage>(
          value: OcrLanguage.urd,
          label: Semantics(
            label: l10n.ocrLanguageUrdu,
            child: const Text('UR'),
          ),
        ),
        ButtonSegment<OcrLanguage>(
          value: OcrLanguage.engUrd,
          label: Semantics(
            label: l10n.ocrLanguageBoth,
            child: const Text('EN+UR'),
          ),
        ),
      ],
      selected: {selectedLanguage},
      onSelectionChanged: enabled
          ? (selection) => onChanged(selection.first)
          : null,
    );
  }
}

class _WordBoxOverlayTile extends StatelessWidget {
  const _WordBoxOverlayTile({
    super.key,
    required this.word,
    required this.isSelected,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.onTap,
  });

  final OcrWordBox word;
  final bool isSelected;
  final double canvasWidth;
  final double canvasHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final left = word.left * canvasWidth;
    final top = word.top * canvasHeight;
    final width = (word.width * canvasWidth).clamp(4.0, canvasWidth);
    final height = (word.height * canvasHeight).clamp(4.0, canvasHeight);

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: Semantics(
        button: true,
        label: 'OCR word ${word.text}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isSelected
                  ? tokens.ocrHighlightActiveFill
                  : tokens.ocrHighlightFill.withValues(alpha: 0.32),
              border: Border.all(
                color: isSelected ? tokens.statusWarning : tokens.brandPrimary,
                width: isSelected ? 2 : 1,
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }
}
