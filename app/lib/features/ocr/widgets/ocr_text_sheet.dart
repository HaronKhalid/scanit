import 'package:flutter/material.dart';

import '../../../core/models/models.dart';
import '../../../core/theme/scanit_theme.dart';
import '../../../core/theme/scanit_tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../ocr_service.dart';

/// Editable OCR text workspace with automatic English LTR / Urdu RTL
/// typography and a bottom action dock for indexing and exporting.
class OcrTextSheet extends StatelessWidget {
  const OcrTextSheet({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.language,
    required this.ocrResult,
    required this.isRunning,
    required this.hasUnsavedChanges,
    required this.onSave,
    required this.onCopy,
    this.onShare,
    this.onExportPdf,
    this.onExportDocx,
    this.selectedWord,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final OcrLanguage language;
  final OcrPageResult? ocrResult;
  final bool isRunning;
  final bool hasUnsavedChanges;
  final VoidCallback onSave;
  final VoidCallback onCopy;
  final VoidCallback? onShare;
  final VoidCallback? onExportPdf;
  final VoidCallback? onExportDocx;
  final OcrWordBox? selectedWord;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            ScanItTokens.spaceLg,
            ScanItTokens.spaceSm,
            ScanItTokens.spaceLg,
            ScanItTokens.spaceSm,
          ),
          child: Wrap(
            spacing: ScanItTokens.spaceSm,
            runSpacing: ScanItTokens.spaceXs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatsBadge(ocrResult: ocrResult, isRunning: isRunning),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) {
                  final useRtl = shouldUseRtlForOcr(
                    language: language,
                    text: value.text,
                  );
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ScanItTokens.spaceSm,
                      vertical: ScanItTokens.spaceXs,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.bgSurfaceElevated,
                      borderRadius: BorderRadius.circular(
                        ScanItTokens.radiusFull,
                      ),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Text(
                      useRtl ? 'RTL · Urdu' : 'LTR',
                      style: textTheme.labelSmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  );
                },
              ),
              if (selectedWord != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceSm,
                    vertical: ScanItTokens.spaceXs,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.brandSecondaryContainer,
                    borderRadius: BorderRadius.circular(
                      ScanItTokens.radiusFull,
                    ),
                  ),
                  child: Text(
                    '${selectedWord!.text} (${selectedWord!.confidence.round()}%)',
                    style: textTheme.labelSmall?.copyWith(
                      color: tokens.onBrandSecondaryContainer,
                    ),
                  ),
                ),
              if (hasUnsavedChanges)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ScanItTokens.spaceSm,
                    vertical: ScanItTokens.spaceXs,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.statusWarningContainer,
                    borderRadius: BorderRadius.circular(
                      ScanItTokens.radiusFull,
                    ),
                  ),
                  child: Text(
                    'Unsaved edits',
                    style: textTheme.labelSmall?.copyWith(
                      color: tokens.statusWarning,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ScanItTokens.spaceLg,
            ),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final isRtl = shouldUseRtlForOcr(
                  language: language,
                  text: value.text,
                );
                final editorStyle = isRtl
                    ? ScanItTheme.urduBodyStyle(context)
                    : textTheme.bodyLarge?.copyWith(
                        fontFamily: ScanItTheme.fontFamilyLatin,
                        fontFamilyFallback: ScanItTheme.fontFallback,
                        height: 1.5,
                      );

                return Semantics(
                  label: l10n.screenOcrTitle,
                  textField: true,
                  multiline: true,
                  child: TextField(
                    key: const ValueKey('ocr_text_editor_field'),
                    controller: controller,
                    focusNode: focusNode,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    textDirection: isRtl
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    textAlign: isRtl ? TextAlign.right : TextAlign.left,
                    style: editorStyle,
                    decoration: InputDecoration(
                      hintText: isRtl
                          ? 'متن یہاں ظاہر ہوگا یا ترمیم کریں...'
                          : 'Run OCR to extract offline text or type here...',
                      hintTextDirection: isRtl
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      contentPadding: const EdgeInsets.all(
                        ScanItTokens.spaceLg,
                      ),
                      filled: true,
                      fillColor: tokens.bgSurface,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: ScanItTokens.spaceMd),
        Container(
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            border: Border(top: BorderSide(color: tokens.borderSubtle)),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: ScanItTokens.spaceLg,
            vertical: ScanItTokens.spaceMd,
          ),
          child: SafeArea(
            top: false,
            child: Wrap(
              spacing: ScanItTokens.spaceSm,
              runSpacing: ScanItTokens.spaceSm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  button: true,
                  label: l10n.actionSave,
                  child: FilledButton.icon(
                    key: const ValueKey('ocr_save_index_button'),
                    onPressed: isRunning ? null : onSave,
                    icon: const Icon(Icons.bookmark_added_outlined, size: 18),
                    label: Text(l10n.actionSave),
                  ),
                ),
                Semantics(
                  button: true,
                  label: l10n.actionCopy,
                  child: OutlinedButton.icon(
                    key: const ValueKey('ocr_copy_dock_button'),
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: Text(l10n.actionCopy),
                  ),
                ),
                if (onShare != null)
                  Semantics(
                    button: true,
                    label: l10n.actionShare,
                    child: OutlinedButton.icon(
                      key: const ValueKey('ocr_share_dock_button'),
                      onPressed: isRunning ? null : onShare,
                      icon: const Icon(Icons.share_outlined, size: 18),
                      label: Text(l10n.actionShare),
                    ),
                  ),
                if (onExportPdf != null)
                  Semantics(
                    button: true,
                    label: l10n.actionExportPdf,
                    child: OutlinedButton.icon(
                      key: const ValueKey('ocr_export_pdf_button'),
                      onPressed: isRunning ? null : onExportPdf,
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: Text(l10n.actionExportPdf),
                    ),
                  ),
                if (onExportDocx != null)
                  Semantics(
                    button: true,
                    label: l10n.actionExportDocx,
                    child: OutlinedButton.icon(
                      key: const ValueKey('ocr_export_docx_button'),
                      onPressed: isRunning ? null : onExportDocx,
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: Text(l10n.actionExportDocx),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StatsBadge extends StatelessWidget {
  const _StatsBadge({required this.ocrResult, required this.isRunning});

  final OcrPageResult? ocrResult;
  final bool isRunning;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final textTheme = Theme.of(context).textTheme;

    final String label;
    if (isRunning) {
      label = 'Recognizing offline...';
    } else if (ocrResult == null) {
      label = 'Offline ready';
    } else {
      final wordCount = ocrResult!.words.isNotEmpty
          ? ocrResult!.words.length
          : ocrResult!.fullText
                .trim()
                .split(RegExp(r'\s+'))
                .where((w) => w.isNotEmpty)
                .length;
      final seconds = (ocrResult!.durationMs / 1000).toStringAsFixed(1);
      label = '$wordCount words · ${seconds}s offline';
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ScanItTokens.spaceMd,
        vertical: ScanItTokens.spaceXs,
      ),
      decoration: BoxDecoration(
        color: tokens.brandPrimaryContainer,
        borderRadius: BorderRadius.circular(ScanItTokens.radiusFull),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isRunning ? Icons.hourglass_top_rounded : Icons.shield_outlined,
            size: 14,
            color: tokens.onBrandPrimaryContainer,
          ),
          const SizedBox(width: ScanItTokens.spaceXs),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: tokens.onBrandPrimaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}
