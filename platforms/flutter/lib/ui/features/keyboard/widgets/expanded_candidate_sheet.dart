import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';

/// Expandable multi-column candidate grid replacing the key deck, supporting long-press suppression.
class ExpandedCandidateSheet extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return SizedBox(
      height: metrics.keyDeckHeight,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '全部候选 (${candidates.length}) · 长按可屏蔽误词',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Semantics(
                  button: true,
                  identifier: 'expanded_backspace',
                  label: '退格',
                  onTap: onBackspace,
                  child: TextButton.icon(
                    onPressed: onBackspace,
                    icon: const Icon(Icons.backspace_outlined, size: 16),
                    label: const Text('退格'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: palette.textPrimary,
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  identifier: 'expanded_close',
                  label: '返回键盘',
                  onTap: onClose,
                  child: TextButton(
                    onPressed: onClose,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: palette.accent,
                    ),
                    child: const Text('返回'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: candidates.isEmpty
                ? Center(
                    child: Text(
                      '暂无更多候选词',
                      style: TextStyle(color: palette.textSecondary),
                    ),
                  )
                : GridView.builder(
                    padding: EdgeInsets.symmetric(
                      horizontal: metrics.horizontalPadding + 4,
                      vertical: 4,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: metrics.candidateColumns,
                      crossAxisSpacing: 6,
                      mainAxisSpacing: 6,
                      mainAxisExtent: 42,
                    ),
                    itemCount: candidates.length,
                    itemBuilder: (context, idx) {
                      final item = candidates[idx];
                      return Semantics(
                        button: true,
                        identifier: 'expanded_cand_$idx',
                        label: item.text,
                        onTap: () => onSelectGlobalCandidate(item.index),
                        child: Material(
                          color: palette.keyBackground,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => onSelectGlobalCandidate(item.index),
                            onLongPress: () => _confirmSuppress(context, item),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: palette.border,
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
                                    color: palette.textPrimary,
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
      onSuppressGlobalCandidate(item.index);
    }
  }
}
