import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/enhancement_params.dart';
import '../../core/theme/scanit_tokens.dart';

/// Temporary in-memory representation of a captured page in a multi-page scan session.
@immutable
class BatchCapturedPage {
  const BatchCapturedPage({
    required this.id,
    required this.sourcePath,
    this.detectedQuad,
    this.rotationQuarterTurns = 0,
    required this.capturedAt,
  });

  final String id;
  final String sourcePath;
  final QuadPoints? detectedQuad;
  final int rotationQuarterTurns;
  final DateTime capturedAt;

  BatchCapturedPage copyWith({
    String? sourcePath,
    QuadPoints? detectedQuad,
    bool clearDetectedQuad = false,
    int? rotationQuarterTurns,
  }) {
    return BatchCapturedPage(
      id: id,
      sourcePath: sourcePath ?? this.sourcePath,
      detectedQuad: clearDetectedQuad
          ? null
          : (detectedQuad ?? this.detectedQuad),
      rotationQuarterTurns:
          (rotationQuarterTurns ?? this.rotationQuarterTurns) % 4,
      capturedAt: capturedAt,
    );
  }
}

/// Horizontal thumbnail review strip displayed during multi-page scanning.
class BatchReviewStrip extends StatelessWidget {
  const BatchReviewStrip({
    super.key,
    required this.pages,
    required this.onRemovePage,
    required this.onTapPage,
    this.selectedIndex,
  });

  final List<BatchCapturedPage> pages;
  final ValueChanged<int> onRemovePage;
  final ValueChanged<int> onTapPage;
  final int? selectedIndex;

  @override
  Widget build(BuildContext context) {
    if (pages.isEmpty) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: ScanItTokens.spaceMd),
        itemCount: pages.length,
        separatorBuilder: (_, _) => const SizedBox(width: ScanItTokens.spaceSm),
        itemBuilder: (context, index) {
          final page = pages[index];
          final isSelected = selectedIndex == index;
          return _BatchThumbnailTile(
            index: index,
            page: page,
            isSelected: isSelected,
            onTap: () => onTapPage(index),
            onRemove: () => onRemovePage(index),
          );
        },
      ),
    );
  }
}

class _BatchThumbnailTile extends StatelessWidget {
  const _BatchThumbnailTile({
    required this.index,
    required this.page,
    required this.isSelected,
    required this.onTap,
    required this.onRemove,
  });

  final int index;
  final BatchCapturedPage page;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final file = File(page.sourcePath);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Semantics(
          label: 'Captured page ${index + 1}',
          button: true,
          excludeSemantics: true,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
            child: Stack(
              children: [
                Container(
                  width: 54,
                  height: 72,
                  decoration: BoxDecoration(
                    color: tokens.bgSurfaceElevated,
                    borderRadius: BorderRadius.circular(ScanItTokens.radiusSm),
                    border: Border.all(
                      color: isSelected
                          ? tokens.scannerQuadStroke
                          : tokens.borderStrong,
                      width: isSelected ? 2 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: file.existsSync()
                      ? Image.file(
                          file,
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.description_outlined,
                            color: Colors.white70,
                          ),
                        )
                      : const Icon(
                          Icons.description_outlined,
                          color: Colors.white70,
                        ),
                ),
                Positioned(
                  left: 4,
                  bottom: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(
                        ScanItTokens.radiusXs,
                      ),
                    ),
                    child: Text(
                      '${index + 1}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          top: -8,
          right: -8,
          child: Semantics(
            label: 'Remove page ${index + 1}',
            button: true,
            excludeSemantics: true,
            child: SizedBox(
              width: 28,
              height: 28,
              child: IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.78),
                  foregroundColor: Colors.white,
                ),
                iconSize: 14,
                onPressed: onRemove,
                icon: const Icon(Icons.close),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
