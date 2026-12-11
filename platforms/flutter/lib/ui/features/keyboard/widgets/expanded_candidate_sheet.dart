import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';

/// Sogou-style 3-column expanded candidate panel:
/// - Left rail (T9 only): live syllable selector (`pin / qin / sho / pi / qi`)
/// - Center: flat hairline-bordered 4-column candidate grid with long-press suppression
/// - Right column (4 equal-height rows): `返回`, `⌫`, `重输`, diagonal `全部 / 单字` toggle
class ExpandedCandidateSheet extends StatefulWidget {
  const ExpandedCandidateSheet({
    super.key,
    required this.palette,
    required this.metrics,
    required this.candidates,
    this.showT9Rail = false,
    this.t9Syllables = const <String>[],
    this.activeT9Syllable,
    this.onT9SyllableTap,
    required this.onSelectGlobalCandidate,
    required this.onSuppressGlobalCandidate,
    required this.onClose,
    required this.onBackspace,
    required this.onReset,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final List<CandidateItem> candidates;
  final bool showT9Rail;
  final List<String> t9Syllables;
  final String? activeT9Syllable;
  final ValueChanged<String>? onT9SyllableTap;
  final ValueChanged<int> onSelectGlobalCandidate;
  final ValueChanged<int> onSuppressGlobalCandidate;
  final VoidCallback onClose;
  final VoidCallback onBackspace;
  final VoidCallback onReset;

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
    final canFilterSingle =
        singleChars.isNotEmpty && singleChars.length < widget.candidates.length;
    final singleMode = _singleCharOnly && canFilterSingle;
    final visible = singleMode ? singleChars : widget.candidates;
    final showRail = widget.showT9Rail && widget.t9Syllables.isNotEmpty;
    final totalHeight =
        widget.metrics.keyDeckHeight + widget.metrics.candidateBarHeight - 4;

    return SizedBox(
      height: totalHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showRail) ...[
            SizedBox(
              width: 56,
              child: Container(
                color: widget.palette.barBackground,
                child: ListView.separated(
                  itemCount: widget.t9Syllables.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: widget.palette.border,
                  ),
                  itemBuilder: (context, idx) {
                    final syl = widget.t9Syllables[idx];
                    final selected = syl == widget.activeT9Syllable;
                    return InkWell(
                      onTap: () => widget.onT9SyllableTap?.call(syl),
                      child: Container(
                        height: 44,
                        alignment: Alignment.center,
                        color: selected
                            ? widget.palette.keyBackground
                            : Colors.transparent,
                        child: Text(
                          syl,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: selected
                                ? widget.palette.accent
                                : widget.palette.textPrimary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Container(width: 0.5, color: widget.palette.border),
          ],
          Expanded(
            child: Container(
              color: widget.palette.keyBackground.withOpacity(0.5),
              child: visible.isEmpty
                  ? Center(
                      child: Text(
                        '暂无更多候选词',
                        style: TextStyle(color: widget.palette.textSecondary),
                      ),
                    )
                  : GridView.builder(
                      padding: EdgeInsets.zero,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            mainAxisExtent: 54,
                          ),
                      itemCount: visible.length,
                      itemBuilder: (context, idx) {
                        final item = visible[idx];
                        final isLastCol = idx % 4 == 3;
                        return Semantics(
                          button: true,
                          identifier: 'expanded_cand_$idx',
                          label: item.text,
                          onTap: () =>
                              widget.onSelectGlobalCandidate(item.index),
                          child: InkWell(
                            onTap: () =>
                                widget.onSelectGlobalCandidate(item.index),
                            onLongPress: () => _confirmSuppress(context, item),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                border: Border(
                                  right: isLastCol
                                      ? BorderSide.none
                                      : BorderSide(
                                          color: widget.palette.border,
                                          width: 0.5,
                                        ),
                                  bottom: BorderSide(
                                    color: widget.palette.border,
                                    width: 0.5,
                                  ),
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  item.text,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: item.text.length >= 3 ? 15 : 18,
                                    fontWeight: FontWeight.w400,
                                    color: widget.palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
          Container(width: 0.5, color: widget.palette.border),
          SizedBox(
            width: 66,
            child: Container(
              color: widget.palette.actionKeyBackground.withOpacity(0.55),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _RightActionCell(
                      semanticsId: 'expanded_close',
                      label: '返回键盘',
                      borderColor: widget.palette.border,
                      onTap: widget.onClose,
                      child: Text(
                        '返回',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: widget.palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _RightActionCell(
                      semanticsId: 'expanded_backspace',
                      label: '退格',
                      borderColor: widget.palette.border,
                      onTap: widget.onBackspace,
                      child: Icon(
                        Icons.backspace_outlined,
                        size: 20,
                        color: widget.palette.textPrimary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _RightActionCell(
                      semanticsId: 'expanded_reset',
                      label: '重输',
                      borderColor: widget.palette.border,
                      onTap: widget.onReset,
                      child: Text(
                        '重输',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: widget.palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _DiagonalFilterToggleCell(
                      palette: widget.palette,
                      singleCharOnly: singleMode,
                      enabled: canFilterSingle,
                      onToggle: () {
                        if (!canFilterSingle) return;
                        setState(() => _singleCharOnly = !_singleCharOnly);
                      },
                    ),
                  ),
                ],
              ),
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
      widget.onSuppressGlobalCandidate(item.index);
    }
  }
}

class _RightActionCell extends StatelessWidget {
  const _RightActionCell({
    required this.semanticsId,
    required this.label,
    required this.borderColor,
    required this.onTap,
    required this.child,
  });

  final String semanticsId;
  final String label;
  final Color borderColor;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      identifier: semanticsId,
      label: label,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: borderColor, width: 0.5)),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _DiagonalFilterToggleCell extends StatelessWidget {
  const _DiagonalFilterToggleCell({
    required this.palette,
    required this.singleCharOnly,
    required this.enabled,
    required this.onToggle,
  });

  final KeyboardPalette palette;
  final bool singleCharOnly;
  final bool enabled;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final opacity = enabled ? 1.0 : 0.45;
    return Semantics(
      button: true,
      identifier: 'expanded_filter_toggle',
      label: singleCharOnly ? '单字过滤中，点击切换全部' : '全部候选中，点击切换单字',
      onTap: enabled ? onToggle : null,
      child: InkWell(
        onTap: enabled ? onToggle : null,
        child: Opacity(
          opacity: opacity,
          child: CustomPaint(
            painter: _DiagonalSlashPainter(
              color: palette.textSecondary.withOpacity(0.38),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      '全部',
                      style: TextStyle(
                        fontSize: singleCharOnly ? 11 : 14,
                        fontWeight: singleCharOnly
                            ? FontWeight.w400
                            : FontWeight.w600,
                        color: singleCharOnly
                            ? palette.textSecondary
                            : palette.textPrimary,
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Text(
                      '单字',
                      style: TextStyle(
                        fontSize: singleCharOnly ? 14 : 11,
                        fontWeight: singleCharOnly
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: singleCharOnly
                            ? palette.accent
                            : palette.textSecondary,
                      ),
                    ),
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

class _DiagonalSlashPainter extends CustomPainter {
  const _DiagonalSlashPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    canvas.drawLine(Offset(cx - 7, cy + 8), Offset(cx + 7, cy - 8), paint);
  }

  @override
  bool shouldRepaint(covariant _DiagonalSlashPainter oldDelegate) =>
      oldDelegate.color != color;
}
