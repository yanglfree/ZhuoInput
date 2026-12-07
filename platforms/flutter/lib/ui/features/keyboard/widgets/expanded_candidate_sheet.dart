import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';

/// Expandable multi-column candidate grid replacing the key deck, supporting single-char filtering
/// and long-press suppression.
class ExpandedCandidateSheet extends StatefulWidget {
  const ExpandedCandidateSheet({
    super.key,
    required this.palette,
    required this.metrics,
    required this.candidates,
    required this.onSelectGlobalCandidate,
    required this.onSuppressGlobalCandidate,
    required this.onClose,
    required this.onBackspace,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final List<CandidateItem> candidates;
  final ValueChanged<int> onSelectGlobalCandidate;
  final ValueChanged<int> onSuppressGlobalCandidate;
  final VoidCallback onClose;
  final VoidCallback onBackspace;

  @override
  State<ExpandedCandidateSheet> createState() => _ExpandedCandidateSheetState();
}

class _ExpandedCandidateSheetState extends State<ExpandedCandidateSheet> {
  bool _singleCharOnly = false;

  @override
  Widget build(BuildContext context) {
    final singleChars = widget.candidates
        .where((c) => c.text.runes.length == 1 && c.comment != '英文')
        .toList(growable: false);
    final showFilter =
        singleChars.isNotEmpty && singleChars.length < widget.candidates.length;
    final singleMode = _singleCharOnly && showFilter;
    final visible = singleMode ? singleChars : widget.candidates;

    return SizedBox(
      height: widget.metrics.keyDeckHeight,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '全部候选 (${widget.candidates.length}) · 长按可屏蔽误词',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: widget.palette.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Semantics(
                  button: true,
                  identifier: 'expanded_backspace',
                  label: '退格',
                  onTap: widget.onBackspace,
                  child: TextButton.icon(
                    onPressed: widget.onBackspace,
                    icon: const Icon(Icons.backspace_outlined, size: 16),
                    label: const Text('退格'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: widget.palette.textPrimary,
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  identifier: 'expanded_close',
                  label: '返回键盘',
                  onTap: widget.onClose,
                  child: TextButton(
                    onPressed: widget.onClose,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: widget.palette.accent,
                    ),
                    child: const Text('返回'),
                  ),
                ),
              ],
            ),
          ),
          if (showFilter)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
              child: Row(
                children: [
                  _buildFilterChip(
                    label: '全部 (${widget.candidates.length})',
                    selected: !singleMode,
                    onTap: () => setState(() => _singleCharOnly = false),
                  ),
                  const SizedBox(width: 6),
                  _buildFilterChip(
                    label: '单字 (${singleChars.length})',
                    selected: singleMode,
                    onTap: () => setState(() => _singleCharOnly = true),
                  ),
                ],
              ),
            ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      '暂无更多候选词',
                      style: TextStyle(color: widget.palette.textSecondary),
                    ),
                  )
                : GridView.builder(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.metrics.horizontalPadding + 4,
                      vertical: 4,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: singleMode
                          ? (widget.metrics.candidateColumns + 1).clamp(5, 8)
                          : widget.metrics.candidateColumns,
                      crossAxisSpacing: 6,
                      mainAxisSpacing: 6,
                      mainAxisExtent: 42,
                    ),
                    itemCount: visible.length,
                    itemBuilder: (context, idx) {
                      final item = visible[idx];
                      return Semantics(
                        button: true,
                        identifier: 'expanded_cand_$idx',
                        label: item.text,
                        onTap: () => widget.onSelectGlobalCandidate(item.index),
                        child: Material(
                          color: widget.palette.keyBackground,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () =>
                                widget.onSelectGlobalCandidate(item.index),
                            onLongPress: () => _confirmSuppress(context, item),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: widget.palette.border,
                                  width: 0.7,
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  item.text,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color: widget.palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? widget.palette.accent
              : widget.palette.keyBackground.withOpacity(0.85),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? widget.palette.accent : widget.palette.border,
            width: 0.7,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? Colors.white : widget.palette.textPrimary,
          ),
        ),
      ),
    );
  }

  Future<void> _confirmSuppress(
    BuildContext context,
    CandidateItem item,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('屏蔽候选词'),
        content: Text('确定要屏蔽或从用户词库删除「${item.text}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('屏蔽'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.onSuppressGlobalCandidate(item.index);
    }
  }
}
