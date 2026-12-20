import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/storage/settings_repository.dart';
import '../../core/theme/scanit_theme.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../library/library_ui.dart';

class _Step {
  const _Step(this.eyebrow, this.title, this.body);

  final String eyebrow;
  final String title;
  final String body;
}

const _steps = [
  _Step(
    'Step 1 · Scan',
    'Auto edge detection',
    'ScanIt finds the page corners and flattens every scan, even when shot '
        'at an angle.',
  ),
  _Step(
    'Step 2 · Read',
    'Open PDFs, Word and slides',
    'Read PDFs, Word, PowerPoint and Excel files right here, and copy text '
        'from any photo with built-in OCR.',
  ),
  _Step(
    'Step 3 · Share',
    'Save, sign and share PDFs',
    'Add your signature, then send a clean PDF. Everything stays on your '
        'phone — no account, no cloud.',
  ),
];

/// First-run onboarding (design: Onboarding). Marks itself as seen as soon
/// as it is shown so it never appears twice.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final PageController _pages = PageController();
  int _index = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_markSeen());
  }

  Future<void> _markSeen() async {
    try {
      await ref.read(settingsRepositoryProvider).markOnboardingSeen();
    } catch (_) {}
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _finish() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  void _goTo(int i) {
    unawaited(
      _pages.animateToPage(
        i,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final isLast = _index == _steps.length - 1;
    return Scaffold(
      backgroundColor: tokens.bgSurface,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
              child: Column(
                children: [
                  SizedBox(
                    height: 44,
                    child: Row(
                      children: [
                        const _BrandMark(size: 32),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'ScanIt',
                            style: TextStyle(
                              fontFamily: ScanItTheme.fontFamilyDisplay,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _finish,
                          style: TextButton.styleFrom(
                            foregroundColor: tokens.textSecondary,
                          ),
                          child: const Text('Skip'),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PageView.builder(
                      controller: _pages,
                      itemCount: _steps.length,
                      onPageChanged: (i) => setState(() => _index = i),
                      itemBuilder: (context, i) => _StepView(
                        step: _steps[i],
                        illustration: _Illustration(index: i),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _steps.length; i++)
                        Semantics(
                          button: true,
                          label: 'Go to step ${i + 1}',
                          child: GestureDetector(
                            onTap: () => _goTo(i),
                            behavior: HitTestBehavior.opaque,
                            child: SizedBox(
                              width: 44,
                              height: 24,
                              child: Center(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: i == _index ? 28 : 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: i == _index
                                        ? tokens.brandPrimary
                                        : tokens.borderStrong,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      if (_index > 0) ...[
                        SizedBox(
                          width: 56,
                          height: 56,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: EdgeInsets.zero,
                              side: BorderSide(
                                color: tokens.borderStrong,
                                width: 1.5,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  ScanItTokens.radiusButton,
                                ),
                              ),
                            ),
                            onPressed: () => _goTo(_index - 1),
                            child: StrokeIcon(
                              rtl ? AppIcons.chevronRight : ScanItIcons.back,
                              semanticLabel: 'Previous step',
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: SizedBox(
                          height: 56,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: tokens.brandPrimary,
                              foregroundColor: tokens.onBrandPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  ScanItTokens.radiusButton,
                                ),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onPressed: isLast
                                ? _finish
                                : () => _goTo(_index + 1),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(isLast ? 'Get started' : 'Next'),
                                if (!isLast) ...[
                                  const SizedBox(width: 8),
                                  StrokeIcon(
                                    rtl
                                        ? AppIcons.arrowLeft
                                        : AppIcons.arrowRight,
                                    size: 20,
                                    color: tokens.onBrandPrimary,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepView extends StatelessWidget {
  const _StepView({required this.step, required this.illustration});

  final _Step step;
  final Widget illustration;

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    return LayoutBuilder(
      builder: (context, c) {
        final artHeight = (c.maxHeight - 190).clamp(120.0, 360.0);
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 20),
              SizedBox(height: artHeight, child: illustration),
              const SizedBox(height: 28),
              SectionLabel(step.eyebrow),
              const SizedBox(height: 10),
              Text(
                step.title,
                style: TextStyle(
                  fontFamily: ScanItTheme.fontFamilyDisplay,
                  fontSize: 28,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                step.body,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.5,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: ScanItTokens.cobalt,
        borderRadius: BorderRadius.circular(size / 4),
      ),
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          StrokeIcon(
            ScanItIcons.scan,
            size: size * 0.75,
            strokeWidth: 2.2,
            color: Colors.white,
          ),
          Container(
            width: size * 0.62,
            height: size * 0.07,
            decoration: BoxDecoration(
              color: ScanItTokens.scanOrange,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}

class _Paper extends StatelessWidget {
  const _Paper({required this.width, required this.height, this.lines = 6});

  final double width;
  final double height;
  final int lines;

  @override
  Widget build(BuildContext context) {
    const widths = [0.6, 1.0, 1.0, 0.8, 1.0, 0.55, 0.9, 0.7];
    return Container(
      width: width,
      height: height,
      padding: EdgeInsets.symmetric(
        horizontal: width * 0.11,
        vertical: height * 0.11,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [
          BoxShadow(
            color: Color(0x240E1526),
            blurRadius: 40,
            offset: Offset(0, 20),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < lines; i++) ...[
            FractionallySizedBox(
              widthFactor: widths[i % widths.length],
              child: Container(
                height: i == 0 ? 6 : 4,
                decoration: BoxDecoration(
                  color: i == 0
                      ? const Color(0xFF9AA6BE)
                      : const Color(0xFFC9D1E0),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 7),
          ],
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(
            color: Color(0x240E1526),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Color(0xFF0E1526),
        ),
        child: child,
      ),
    );
  }
}

class _Illustration extends StatelessWidget {
  const _Illustration({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1B2A66) : ScanItTokens.cobaltSoft,
        borderRadius: BorderRadius.circular(28),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, c) {
          final h = c.maxHeight;
          final w = c.maxWidth;
          switch (index) {
            case 0:
              final phoneH = h * 0.84;
              final phoneW = phoneH * 0.57;
              return Stack(
                children: [
                  Positioned(
                    left: (w - phoneW) / 2,
                    top: h * 0.08,
                    child: Container(
                      width: phoneW,
                      height: phoneH,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: ScanItTokens.night,
                        borderRadius: BorderRadius.circular(32),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF151B29),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        alignment: Alignment.center,
                        child: Transform.rotate(
                          angle: -0.1,
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: const Color(0xFF4F7BFF),
                                width: 2,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: _Paper(
                              width: phoneW * 0.6,
                              height: phoneH * 0.48,
                              lines: 5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: w / 2,
                    top: h * 0.7,
                    child: const _Pill(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StrokeIcon(
                            AppIcons.check,
                            size: 18,
                            strokeWidth: 2.25,
                            color: ScanItTokens.toolEditInk,
                          ),
                          SizedBox(width: 8),
                          Text('Edges found'),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            case 1:
              return Stack(
                children: [
                  Positioned(
                    left: w * 0.1,
                    top: h * 0.12,
                    child: _Paper(width: w * 0.5, height: h * 0.73, lines: 9),
                  ),
                  Positioned(
                    left: w * 0.07,
                    top: h * 0.62,
                    child: Container(
                      width: w * 0.56,
                      height: 4,
                      decoration: BoxDecoration(
                        color: ScanItTokens.scanOrange,
                        borderRadius: BorderRadius.circular(2),
                        boxShadow: const [
                          BoxShadow(color: Color(0x99F26B1D), blurRadius: 12),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: w * 0.05,
                    top: h * 0.3,
                    child: Container(
                      width: w * 0.44,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x290E1526),
                            blurRadius: 28,
                            offset: Offset(0, 12),
                          ),
                        ],
                      ),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'PDF · DOCX · PPTX',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: Color(0xFF1A3BB0),
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Text copied\nInvoice #4821',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: Color(0xFF0E1526),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            default:
              return Stack(
                children: [
                  Positioned(
                    left: (w - w * 0.42) / 2,
                    top: h * 0.13,
                    child: _Paper(width: w * 0.42, height: h * 0.56),
                  ),
                  Positioned(
                    left: w * 0.62,
                    top: h * 0.08,
                    child: const _Bubble(iconPath: ScanItIcons.document),
                  ),
                  Positioned(
                    left: w * 0.12,
                    top: h * 0.54,
                    child: const _Bubble(iconPath: AppIcons.share),
                  ),
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 24,
                    child: Center(
                      child: _Pill(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 4,
                              backgroundColor: ScanItTokens.toolEditInk,
                            ),
                            SizedBox(width: 8),
                            Text('Saved on this device'),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
          }
        },
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.iconPath});

  final String iconPath;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x240E1526),
            blurRadius: 28,
            offset: Offset(0, 12),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: StrokeIcon(iconPath, size: 30, color: ScanItTokens.cobalt),
    );
  }
}
