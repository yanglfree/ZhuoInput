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

  static const List<String> _commonEmojis = <String>[
    '😂',
    '🤣',
    '😊',
    '😍',
    '😘',
    '😭',
    '😅',
    '🙏',
    '👍',
    '👌',
    '👏',
    '❤️',
    '🔥',
    '🎉',
    '🤔',
    '😎',
    '🥳',
    '😴',
    '🥺',
    '😤',
    '🤝',
    '😀',
    '😉',
    '😇',
    '🥰',
    '😋',
    '😜',
    '🤗',
  ];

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
                            panelMode: viewModel.panelMode,
                            isExpanded:
                                viewModel.panelMode ==
                                KeyboardPanelMode.expandedCandidates,
                            onSelectCandidate: viewModel.onCandidateTap,
                            onStepPage: viewModel.onStepPage,
                            onToggleExpand: viewModel.toggleExpandedCandidates,
                            onOpenQuickMenu: () => viewModel.togglePanelMode(
                              KeyboardPanelMode.quickMenu,
                            ),
                            onOpenEmoji: () => viewModel.togglePanelMode(
                              KeyboardPanelMode.emoji,
                            ),
                            onOpenLayoutPicker: () => viewModel.togglePanelMode(
                              KeyboardPanelMode.layoutPicker,
                            ),
                            onOpenVoice: () => viewModel.togglePanelMode(
                              KeyboardPanelMode.voice,
                            ),
                            onToggleCharset: viewModel.onToggleCharset,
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
          showT9Rail: viewModel.layoutMode == SoftKeyboardLayout.t9,
          t9Syllables: viewModel.t9Syllables,
          activeT9Syllable: viewModel.activeT9Syllable,
          onT9SyllableTap: viewModel.onT9SyllableTap,
          onSelectGlobalCandidate: viewModel.onExpandedCandidateTap,
          onSuppressGlobalCandidate: viewModel.onSuppressCandidate,
          onClose: viewModel.returnToLetters,
          onBackspace: viewModel.onBackspaceTap,
          onReset: viewModel.onClearCompositionTap,
        );

      case KeyboardPanelMode.quickMenu:
        return _buildQuickMenuPanel(palette, metrics);

      case KeyboardPanelMode.layoutPicker:
        return _buildLayoutPickerPanel(palette, metrics);

      case KeyboardPanelMode.emoji:
        return _buildEmojiPanel(palette, metrics);

      case KeyboardPanelMode.voice:
        return _buildVoicePanel(palette, metrics);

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

  Widget _buildQuickMenuPanel(
    KeyboardPalette palette,
    KeyboardLayoutMetrics metrics,
  ) {
    return SizedBox(
      height: metrics.keyDeckHeight,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: GridView.count(
                crossAxisCount: 3,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 1.9,
                children: [
                  _OverlayActionCard(
                    label: viewModel.response.isChineseMode
                        ? '中/英: 中文'
                        : '中/英: 英文',
                    active: viewModel.response.isChineseMode,
                    palette: palette,
                    onTap: viewModel.onToggleInputMode,
                  ),
                  _OverlayActionCard(
                    label: viewModel.response.isChinesePunct ? '中文标点' : '英文标点',
                    active: viewModel.response.isChinesePunct,
                    palette: palette,
                    onTap: viewModel.onTogglePunctuation,
                  ),
                  _OverlayActionCard(
                    label: viewModel.response.isTraditional ? '繁体输出' : '简体输出',
                    active: viewModel.response.isTraditional,
                    palette: palette,
                    onTap: viewModel.onToggleCharset,
                  ),
                  _OverlayActionCard(
                    label: '符号大全',
                    active: false,
                    palette: palette,
                    onTap: viewModel.openNumericSymbols,
                  ),
                  _OverlayActionCard(
                    label: '拼音九键',
                    active: viewModel.layoutMode == SoftKeyboardLayout.t9,
                    palette: palette,
                    onTap: () => viewModel.setLayoutMode(SoftKeyboardLayout.t9),
                  ),
                  _OverlayActionCard(
                    label: '手写输入',
                    active:
                        viewModel.layoutMode == SoftKeyboardLayout.handwriting,
                    palette: palette,
                    onTap: () =>
                        viewModel.setLayoutMode(SoftKeyboardLayout.handwriting),
                  ),
                ],
              ),
            ),
          ),
          _OverlayReturnFooter(
            palette: palette,
            onReturn: viewModel.returnToLetters,
          ),
        ],
      ),
    );
  }

  Widget _buildLayoutPickerPanel(
    KeyboardPalette palette,
    KeyboardLayoutMetrics metrics,
  ) {
    return SizedBox(
      height: metrics.keyDeckHeight,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _LayoutChoiceCard(
                      icon: Icons.dialpad_rounded,
                      label: '拼音九键',
                      selected: viewModel.layoutMode == SoftKeyboardLayout.t9,
                      palette: palette,
                      onTap: () =>
                          viewModel.setLayoutMode(SoftKeyboardLayout.t9),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _LayoutChoiceCard(
                      icon: Icons.keyboard_rounded,
                      label: '拼音全键',
                      selected:
                          viewModel.layoutMode == SoftKeyboardLayout.qwerty,
                      palette: palette,
                      onTap: () =>
                          viewModel.setLayoutMode(SoftKeyboardLayout.qwerty),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _LayoutChoiceCard(
                      icon: Icons.draw_rounded,
                      label: '手写输入',
                      selected:
                          viewModel.layoutMode ==
                          SoftKeyboardLayout.handwriting,
                      palette: palette,
                      onTap: () => viewModel.setLayoutMode(
                        SoftKeyboardLayout.handwriting,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _OverlayReturnFooter(
            palette: palette,
            onReturn: viewModel.returnToLetters,
          ),
        ],
      ),
    );
  }

  Widget _buildEmojiPanel(
    KeyboardPalette palette,
    KeyboardLayoutMetrics metrics,
  ) {
    return SizedBox(
      height: metrics.keyDeckHeight,
      child: Column(
        children: [
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisExtent: 42,
              ),
              itemCount: _commonEmojis.length,
              itemBuilder: (context, idx) {
                final emoji = _commonEmojis[idx];
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => viewModel.onDirectSymbolTap(emoji),
                  child: Center(
                    child: Text(emoji, style: const TextStyle(fontSize: 24)),
                  ),
                );
              },
            ),
          ),
          _OverlayReturnFooter(
            palette: palette,
            onReturn: viewModel.returnToLetters,
          ),
        ],
      ),
    );
  }

  Widget _buildVoicePanel(
    KeyboardPalette palette,
    KeyboardLayoutMetrics metrics,
  ) {
    return SizedBox(
      height: metrics.keyDeckHeight,
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: palette.accent.withOpacity(0.16),
                      ),
                      child: Icon(
                        Icons.mic_rounded,
                        size: 28,
                        color: palette.accent,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '语音输入 · 离线隐私模式',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '请在系统键盘中使用设备离线听写，或切换手写与九宫格输入',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _OverlayReturnFooter(
            palette: palette,
            onReturn: viewModel.returnToLetters,
          ),
        ],
      ),
    );
  }
}

class _OverlayActionCard extends StatelessWidget {
  const _OverlayActionCard({
    required this.label,
    required this.active,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool active;
  final KeyboardPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? palette.accent : palette.keyBackground,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: active ? palette.accentText : palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _LayoutChoiceCard extends StatelessWidget {
  const _LayoutChoiceCard({
    required this.icon,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final KeyboardPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? palette.accent : palette.keyBackground,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 28,
              color: selected ? palette.accentText : palette.textPrimary,
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: selected ? palette.accentText : palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverlayReturnFooter extends StatelessWidget {
  const _OverlayReturnFooter({required this.palette, required this.onReturn});

  final KeyboardPalette palette;
  final VoidCallback onReturn;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.border, width: 0.5)),
      ),
      child: TextButton(
        onPressed: onReturn,
        child: Text(
          '返回',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: palette.textPrimary,
          ),
        ),
      ),
    );
  }
}
