import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';

/// Top bar of the soft keyboard: shows preedit+caret & horizontal candidates when composing,
/// or quick mode toggles (`中/英`, `简/繁`, `标点`, `26/9键`, `收起`) when idle.
class CandidateBar extends StatelessWidget {
  const CandidateBar({
    super.key,
    required this.palette,
    required this.metrics,
    required this.response,
    required this.layoutMode,
    required this.isExpanded,
    required this.onSelectCandidate,
    required this.onStepPage,
    required this.onToggleExpand,
    required this.onToggleInputMode,
    required this.onToggleCharset,
    required this.onTogglePunctuation,
    required this.onToggleLayout,
    this.onSelectLayout,
    required this.onHideKeyboard,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final EngineKeyResponse response;
  final SoftKeyboardLayout layoutMode;
  final bool isExpanded;
  final ValueChanged<int> onSelectCandidate;
  final ValueChanged<bool> onStepPage;
  final VoidCallback onToggleExpand;
  final VoidCallback onToggleInputMode;
  final VoidCallback onToggleCharset;
  final VoidCallback onTogglePunctuation;
  final VoidCallback onToggleLayout;
  final ValueChanged<SoftKeyboardLayout>? onSelectLayout;
  final VoidCallback onHideKeyboard;

  @override
  Widget build(BuildContext context) {
    final isComposing = response.preeditText.isNotEmpty;
    final showCandidates = isComposing || response.candidates.isNotEmpty;
    return Container(
      color: palette.barBackground,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isComposing)
            Container(
              height: metrics.preeditBarHeight,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: palette.border, width: 0.5),
                ),
              ),
              child: Semantics(
                identifier: 'preedit_text',
                label: '拼音串 ${response.preeditText}',
                child: Text(
                  _formatPreeditWithCaret(
                    response.preeditText,
                    response.preeditCaretUtf16,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: metrics.isLandscapeCompact ? 12 : 13,
                    fontWeight: FontWeight.w500,
                    color: palette.accent,
                  ),
                ),
              ),
            ),
          SizedBox(
            height: metrics.candidateBarHeight,
            child: showCandidates ? _buildCandidateRow() : _buildQuickToolbar(),
          ),
        ],
      ),
    );
  }

  String _formatPreeditWithCaret(String text, int caretUtf16) {
    final safeCaret = caretUtf16.clamp(0, text.length);
    if (safeCaret == text.length) {
      return '$text|';
    }
    return '${text.substring(0, safeCaret)}|${text.substring(safeCaret)}';
  }

  Widget _buildCandidateRow() {
    final candidates = response.candidates;
    return Row(
      children: [
        Expanded(
          child: candidates.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    '暂无匹配候选',
                    style: TextStyle(
                      fontSize: 14,
                      color: palette.textSecondary,
                    ),
                  ),
                )
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  itemCount: candidates.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final item = candidates[idx];
                    final isHighlighted = idx == response.highlightedIndex;
                    return Semantics(
                      button: true,
                      identifier: 'cand_$idx',
                      label: item.text,
                      onTap: () => onSelectCandidate(idx),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => onSelectCandidate(idx),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isHighlighted
                                ? palette.accent
                                : palette.keyBackground.withOpacity(0.65),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isHighlighted
                                  ? palette.accent
                                  : palette.border,
                              width: 0.6,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                item.text,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: isHighlighted
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: isHighlighted
                                      ? palette.accentText
                                      : palette.textPrimary,
                                ),
                              ),
                              if (item.comment.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                Text(
                                  item.comment,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isHighlighted
                                        ? palette.accentText.withOpacity(0.85)
                                        : palette.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (response.hasPrevPage || response.hasNextPage) ...[
          _BarIconButton(
            semanticsId: 'cand_prev_page',
            label: '上一页候选',
            icon: Icons.chevron_left_rounded,
            enabled: response.hasPrevPage,
            palette: palette,
            onTap: () => onStepPage(false),
          ),
          _BarIconButton(
            semanticsId: 'cand_next_page',
            label: '下一页候选',
            icon: Icons.chevron_right_rounded,
            enabled: response.hasNextPage,
            palette: palette,
            onTap: () => onStepPage(true),
          ),
        ],
        _BarIconButton(
          semanticsId: 'key_expand_candidates',
          label: isExpanded ? '收起候选' : '展开更多候选',
          icon: isExpanded
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_down_rounded,
          enabled: candidates.isNotEmpty,
          palette: palette,
          onTap: onToggleExpand,
        ),
      ],
    );
  }

  Widget _buildQuickToolbar() {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                _ToolbarChip(
                  semanticsId: 'key_mode_toggle',
                  label: response.isChineseMode ? '中' : '英',
                  active: response.isChineseMode,
                  palette: palette,
                  onTap: onToggleInputMode,
                ),
                const SizedBox(width: 6),
                _ToolbarChip(
                  semanticsId: 'key_charset_toggle',
                  label: response.isTraditional ? '繁' : '简',
                  active: response.isTraditional,
                  palette: palette,
                  onTap: onToggleCharset,
                ),
                const SizedBox(width: 6),
                _ToolbarChip(
                  semanticsId: 'key_punct_toggle',
                  label: response.isChinesePunct ? '中标点' : '英标点',
                  active: false,
                  palette: palette,
                  onTap: onTogglePunctuation,
                ),
                const SizedBox(width: 6),
                _ToolbarChip(
                  semanticsId: 'key_layout_toggle',
                  label: layoutMode == SoftKeyboardLayout.qwerty ? '9键' : '26键',
                  active: layoutMode == SoftKeyboardLayout.t9,
                  palette: palette,
                  onTap: () {
                    if (onSelectLayout != null) {
                      onSelectLayout!(
                        layoutMode == SoftKeyboardLayout.qwerty
                            ? SoftKeyboardLayout.t9
                            : SoftKeyboardLayout.qwerty,
                      );
                    } else {
                      onToggleLayout();
                    }
                  },
                ),
                const SizedBox(width: 6),
                _ToolbarChip(
                  semanticsId: 'key_handwriting_toggle',
                  label: layoutMode == SoftKeyboardLayout.handwriting
                      ? '9键'
                      : '手写',
                  active: layoutMode == SoftKeyboardLayout.handwriting,
                  palette: palette,
                  onTap: () {
                    if (onSelectLayout != null) {
                      onSelectLayout!(
                        layoutMode == SoftKeyboardLayout.handwriting
                            ? SoftKeyboardLayout.t9
                            : SoftKeyboardLayout.handwriting,
                      );
                    } else {
                      onToggleLayout();
                    }
                  },
                ),
              ],
            ),
          ),
        ),
        _BarIconButton(
          semanticsId: 'key_hide_keyboard',
          label: '收起键盘',
          icon: Icons.keyboard_hide_outlined,
          enabled: true,
          palette: palette,
          onTap: onHideKeyboard,
        ),
      ],
    );
  }
}

class _ToolbarChip extends StatelessWidget {
  const _ToolbarChip({
    required this.semanticsId,
    required this.label,
    required this.active,
    required this.palette,
    required this.onTap,
  });

  final String semanticsId;
  final String label;
  final bool active;
  final KeyboardPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      identifier: semanticsId,
      label: label,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active
                ? palette.accent.withOpacity(0.16)
                : palette.keyBackground.withOpacity(0.75),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active ? palette.accent : palette.border,
              width: 0.8,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: active ? palette.accent : palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _BarIconButton extends StatelessWidget {
  const _BarIconButton({
    required this.semanticsId,
    required this.label,
    required this.icon,
    required this.enabled,
    required this.palette,
    required this.onTap,
  });

  final String semanticsId;
  final String label;
  final IconData icon;
  final bool enabled;
  final KeyboardPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      identifier: semanticsId,
      label: label,
      onTap: enabled ? onTap : null,
      child: IconButton(
        onPressed: enabled ? onTap : null,
        icon: Icon(
          icon,
          size: 21,
          color: enabled
              ? palette.textPrimary
              : palette.textSecondary.withOpacity(0.45),
        ),
        visualDensity: VisualDensity.compact,
        tooltip: label,
      ),
    );
  }
}
