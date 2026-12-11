import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';

/// Top bar of the soft keyboard: shows preedit+caret & horizontal candidates when composing,
/// preedit-only when expanded (Sogou-style), or a 6-icon circular function toolbar when idle:
/// `[卓/快捷设置] [表情] [键盘模式] [语音输入] [简/繁] [收起 ⌄]`.
class CandidateBar extends StatelessWidget {
  const CandidateBar({
    super.key,
    required this.palette,
    required this.metrics,
    required this.response,
    required this.panelMode,
    required this.isExpanded,
    required this.onSelectCandidate,
    required this.onStepPage,
    required this.onToggleExpand,
    required this.onOpenQuickMenu,
    required this.onOpenEmoji,
    required this.onOpenLayoutPicker,
    required this.onOpenVoice,
    required this.onToggleCharset,
    required this.onHideKeyboard,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final EngineKeyResponse response;
  final KeyboardPanelMode panelMode;
  final bool isExpanded;
  final ValueChanged<int> onSelectCandidate;
  final ValueChanged<bool> onStepPage;
  final VoidCallback onToggleExpand;
  final VoidCallback onOpenQuickMenu;
  final VoidCallback onOpenEmoji;
  final VoidCallback onOpenLayoutPicker;
  final VoidCallback onOpenVoice;
  final VoidCallback onToggleCharset;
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
              height: isExpanded
                  ? metrics.preeditBarHeight + 4
                  : metrics.preeditBarHeight,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12),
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
                    fontSize: metrics.isLandscapeCompact ? 12 : 14,
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ),
          if (!isExpanded)
            SizedBox(
              height: metrics.candidateBarHeight,
              child: showCandidates
                  ? _buildCandidateRow()
                  : _buildIconToolbar(),
            ),
        ],
      ),
    );
  }

  String _formatPreeditWithCaret(String text, int caretUtf16) {
    final safeCaret = caretUtf16.clamp(0, text.length);
    if (safeCaret == text.length) {
      return text;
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

  Widget _buildIconToolbar() {
    final btnSize = (metrics.candidateBarHeight - 8).clamp(30.0, 38.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _CircleToolbarButton(
            semanticsId: 'key_quick_menu',
            tooltip: '快捷设置',
            size: btnSize,
            active: panelMode == KeyboardPanelMode.quickMenu,
            palette: palette,
            onTap: onOpenQuickMenu,
            child: Text(
              '卓',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: panelMode == KeyboardPanelMode.quickMenu
                    ? palette.accent
                    : palette.textPrimary,
              ),
            ),
          ),
          _CircleToolbarButton(
            semanticsId: 'key_emoji_panel',
            tooltip: '表情',
            size: btnSize,
            active: panelMode == KeyboardPanelMode.emoji,
            palette: palette,
            onTap: onOpenEmoji,
            child: Icon(
              Icons.sentiment_satisfied_alt_rounded,
              size: 20,
              color: panelMode == KeyboardPanelMode.emoji
                  ? palette.accent
                  : palette.textPrimary,
            ),
          ),
          _CircleToolbarButton(
            semanticsId: 'key_layout_picker',
            tooltip: '键盘模式',
            size: btnSize,
            active: panelMode == KeyboardPanelMode.layoutPicker,
            palette: palette,
            onTap: onOpenLayoutPicker,
            child: Icon(
              Icons.keyboard_alt_outlined,
              size: 20,
              color: panelMode == KeyboardPanelMode.layoutPicker
                  ? palette.accent
                  : palette.textPrimary,
            ),
          ),
          _CircleToolbarButton(
            semanticsId: 'key_voice_input',
            tooltip: '语音输入',
            size: btnSize,
            active: panelMode == KeyboardPanelMode.voice,
            palette: palette,
            onTap: onOpenVoice,
            child: Icon(
              Icons.mic_none_rounded,
              size: 20,
              color: panelMode == KeyboardPanelMode.voice
                  ? palette.accent
                  : palette.textPrimary,
            ),
          ),
          _CircleToolbarButton(
            semanticsId: 'key_charset_toggle',
            tooltip: response.isTraditional ? '繁体' : '简体',
            size: btnSize,
            active: response.isTraditional,
            palette: palette,
            onTap: onToggleCharset,
            child: Text(
              response.isTraditional ? '繁' : '简',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: response.isTraditional
                    ? palette.accent
                    : palette.textPrimary,
              ),
            ),
          ),
          _CircleToolbarButton(
            semanticsId: 'key_hide_keyboard',
            tooltip: '收起键盘',
            size: btnSize,
            active: false,
            palette: palette,
            onTap: onHideKeyboard,
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 22,
              color: palette.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _CircleToolbarButton extends StatelessWidget {
  const _CircleToolbarButton({
    required this.semanticsId,
    required this.tooltip,
    required this.size,
    required this.active,
    required this.palette,
    required this.onTap,
    required this.child,
  });

  final String semanticsId;
  final String tooltip;
  final double size;
  final bool active;
  final KeyboardPalette palette;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      identifier: semanticsId,
      label: tooltip,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: palette.keyBackground.withOpacity(active ? 1.0 : 0.92),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Center(child: child),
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
