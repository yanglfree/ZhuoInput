import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';
import '../keyboard_view_model.dart';
import 'candidate_bar.dart';
import 'expanded_candidate_sheet.dart';
import 'handwriting_pad.dart';
import 'numeric_symbol_panel.dart';
import 'qwerty_key_grid.dart';
import 't9_key_grid.dart';

/// Complete responsive ZhuoInput touch soft keyboard powered by [KeyboardViewModel].
class ZhuoSoftKeyboard extends StatelessWidget {
  const ZhuoSoftKeyboard({
    super.key,
    required this.viewModel,
    this.includeBottomSafeArea = true,
  });

  final KeyboardViewModel viewModel;
  final bool includeBottomSafeArea;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final brightness = Theme.of(context).brightness;
        final palette = KeyboardPalette.resolve(
          viewModel.config.candidateTheme,
          brightness,
        );
        final mediaQuery = MediaQuery.of(context);
        final safePadding = includeBottomSafeArea
            ? mediaQuery.padding
            : EdgeInsets.zero;

        return LayoutBuilder(
          builder: (context, constraints) {
            final viewportSize = mediaQuery.size;
            final metrics = KeyboardLayoutMetrics.fromConstraints(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth,
                maxHeight: viewportSize.height,
              ),
              safePadding: safePadding,
              heightScale: viewModel.config.keyboardHeightScale,
              textScaler: mediaQuery.textScaler,
            );

            return Container(
              width: double.infinity,
              color: palette.background,
              padding: EdgeInsets.only(bottom: metrics.bottomSafePadding),
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: metrics.maxContentWidth,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CandidateBar(
                            palette: palette,
                            metrics: metrics,
                            response: viewModel.response,
                            layoutMode: viewModel.layoutMode,
                            isExpanded:
                                viewModel.panelMode ==
                                KeyboardPanelMode.expandedCandidates,
                            onSelectCandidate: viewModel.onCandidateTap,
                            onStepPage: viewModel.onStepPage,
                            onToggleExpand: viewModel.toggleExpandedCandidates,
                            onToggleInputMode: viewModel.onToggleInputMode,
                            onToggleCharset: viewModel.onToggleCharset,
                            onTogglePunctuation: viewModel.onTogglePunctuation,
                            onToggleLayout: viewModel.toggleLayoutMode,
                            onSelectLayout: viewModel.setLayoutMode,
                            onHideKeyboard: viewModel.requestHideKeyboard,
                          ),
                          _buildPanelBody(palette, metrics),
                        ],
                      ),
                    ),
                  ),
                  if (viewModel.hudMessage != null)
                    Positioned(
                      top: 6,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accent,
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: palette.shadow,
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Text(
                            viewModel.hudMessage!,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: palette.accentText,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPanelBody(
    KeyboardPalette palette,
    KeyboardLayoutMetrics metrics,
  ) {
    switch (viewModel.panelMode) {
      case KeyboardPanelMode.expandedCandidates:
        return ExpandedCandidateSheet(
          palette: palette,
          metrics: metrics,
          candidates: viewModel.expandedCandidates,
          onSelectGlobalCandidate: viewModel.onExpandedCandidateTap,
          onSuppressGlobalCandidate: viewModel.onSuppressCandidate,
          onClose: viewModel.returnToLetters,
          onBackspace: viewModel.onBackspaceTap,
        );

      case KeyboardPanelMode.numericSymbols:
        return RepaintBoundary(
          child: NumericSymbolPanel(
            palette: palette,
            metrics: metrics,
            category: viewModel.symbolCategory,
            onSelectCategory: viewModel.selectSymbolCategory,
            onSymbolTap: viewModel.onDirectSymbolTap,
            onBackspaceTap: viewModel.onBackspaceTap,
            onSpaceTap: viewModel.onSpaceTap,
            onEnterTap: viewModel.onEnterTap,
            onReturnLetters: viewModel.returnToLetters,
          ),
        );

      case KeyboardPanelMode.letters:
        if (viewModel.layoutMode == SoftKeyboardLayout.handwriting) {
          return HandwritingPad(
            palette: palette,
            metrics: metrics,
            strokes: viewModel.rawHandwritingStrokes,
            repaintNotifier: viewModel.handwritingRepaintNotifier,
            hasModel: viewModel.hasHandwritingModel,
            hasPendingCandidates:
                viewModel.isHandwritingCandidatesActive &&
                viewModel.response.candidates.isNotEmpty,
            strokeWidth: viewModel.config.handwritingStrokeWidth,
            inkColorOption: viewModel.config.handwritingInkColor,
            onStrokeStart: viewModel.onHandwritingStrokeStart,
            onStrokeUpdate: viewModel.onHandwritingStrokeUpdate,
            onStrokeEnd: viewModel.onHandwritingStrokeEnd,
            onUndoOrBackspaceTap: viewModel.onHandwritingUndoStroke,
            onClearTap: viewModel.onHandwritingClear,
            onSpaceTap: viewModel.onSpaceTap,
            onEnterTap: viewModel.onEnterTap,
            onSymbolsTap: viewModel.openNumericSymbols,
            onPunctuationTap: viewModel.onDirectSymbolTap,
          );
        }
        if (viewModel.layoutMode == SoftKeyboardLayout.t9) {
          return RepaintBoundary(
            child: T9KeyGrid(
              palette: palette,
              metrics: metrics,
              isComposing: viewModel.isComposing,
              isChineseMode: viewModel.response.isChineseMode,
              t9Syllables: viewModel.t9Syllables,
              activeSyllable: viewModel.activeT9Syllable,
              onDigitTap: viewModel.onLetterOrDigitTap,
              onSyllableTap: viewModel.onT9SyllableTap,
              onPunctuationTap: viewModel.onDirectSymbolTap,
              onApostropheTap: viewModel.onT9ApostropheTap,
              onBackspaceTap: viewModel.onBackspaceTap,
              onClearTap: viewModel.onClearCompositionTap,
              onSpaceTap: viewModel.onSpaceTap,
              onEnterTap: viewModel.onEnterTap,
              onSymbolsTap: viewModel.openNumericSymbols,
            ),
          );
        }
        return RepaintBoundary(
          child: QwertyKeyGrid(
            palette: palette,
            metrics: metrics,
            schema: viewModel.config.pinyinSchema,
            shiftState: viewModel.shiftState,
            isComposing: viewModel.isComposing,
            isChineseMode: viewModel.response.isChineseMode,
            enablePopup: viewModel.config.enableKeyPopup,
            onLetterTap: viewModel.onLetterOrDigitTap,
            onShiftTap: viewModel.onShiftTap,
            onBackspaceTap: viewModel.onBackspaceTap,
            onSpaceTap: viewModel.onSpaceTap,
            onEnterTap: viewModel.onEnterTap,
            onSymbolsTap: viewModel.openNumericSymbols,
            onCommaOrApostropheTap: () {
              if (viewModel.isComposing) {
                viewModel.onDirectSymbolTap("'");
              } else {
                viewModel.onDirectSymbolTap(',');
              }
            },
            onDotTap: () => viewModel.onDirectSymbolTap('.'),
            onSpaceSwipeDelta: viewModel.onSpaceSwipeDelta,
          ),
        );
    }
  }
}
