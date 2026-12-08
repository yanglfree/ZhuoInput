import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../domain/models/mobile_config.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';
import 'key_cap_button.dart';

/// Sogou-aligned touch handwriting pad with 米字格 guide grid, smooth quadratic Bezier ink,
/// left punctuation rail, right undo/clear/confirm keys, and bottom bar.
class HandwritingPad extends StatelessWidget {
  const HandwritingPad({
    super.key,
    required this.palette,
    required this.metrics,
    required this.strokes,
    this.repaintNotifier,
    required this.hasModel,
    required this.hasPendingCandidates,
    required this.strokeWidth,
    required this.inkColorOption,
    required this.onStrokeStart,
    required this.onStrokeUpdate,
    required this.onStrokeEnd,
    required this.onUndoOrBackspaceTap,
    required this.onClearTap,
    required this.onSpaceTap,
    required this.onEnterTap,
    required this.onSymbolsTap,
    required this.onPunctuationTap,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final List<List<Offset>> strokes;
  final ValueListenable<int>? repaintNotifier;
  final bool hasModel;
  final bool hasPendingCandidates;
  final double strokeWidth;
  final HandwritingInkColor inkColorOption;
  final ValueChanged<Offset> onStrokeStart;
  final ValueChanged<Offset> onStrokeUpdate;
  final VoidCallback onStrokeEnd;
  final VoidCallback onUndoOrBackspaceTap;
  final VoidCallback onClearTap;
  final VoidCallback onSpaceTap;
  final VoidCallback onEnterTap;
  final VoidCallback onSymbolsTap;
  final ValueChanged<String> onPunctuationTap;

  static const List<String> _railPuncts = <String>[
    '，',
    '。',
    '？',
    '！',
    '、',
    '：',
    '…',
    '“',
    '”',
  ];

  Color _resolveInkColor() {
    switch (inkColorOption) {
      case HandwritingInkColor.theme:
        return palette.textPrimary;
      case HandwritingInkColor.ink:
        return palette.textPrimary.computeLuminance() > 0.5
            ? Colors.white
            : const Color(0xFF111827);
      case HandwritingInkColor.blue:
        return palette.accent;
      case HandwritingInkColor.crimson:
        return const Color(0xFFDC2626);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gap = metrics.keyGap;
    final deckHeight = metrics.keyDeckHeight - 8;
    final keyH = metrics.keyHeight;
    final leftWidth = metrics.isCompactWidth ? 48.0 : 54.0;
    final rightWidth = metrics.isCompactWidth ? 58.0 : 66.0;
    final inkColor = _resolveInkColor();

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: metrics.horizontalPadding,
        vertical: 4,
      ),
      child: SizedBox(
        height: deckHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Left column: scrollable punctuation rail + bottom 符
            SizedBox(
              width: leftWidth,
              child: Column(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: palette.actionKeyBackground.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.border, width: 0.7),
                      ),
                      child: ListView.separated(
                        padding: const EdgeInsets.all(4),
                        itemCount: _railPuncts.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                        itemBuilder: (context, idx) {
                          final p = _railPuncts[idx];
                          return Semantics(
                            button: true,
                            identifier: 'hw_punct_$idx',
                            label: p,
                            onTap: () => onPunctuationTap(p),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => onPunctuationTap(p),
                              child: Container(
                                height: 28,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: palette.keyBackground,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  p,
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  SizedBox(height: metrics.rowGap),
                  KeyCapButton(
                    semanticsId: 'hw_key_symbols_left',
                    semanticsLabel: '符号',
                    label: '符',
                    palette: palette,
                    height: keyH,
                    isAction: true,
                    fontSize: 15,
                    onTap: onSymbolsTap,
                  ),
                ],
              ),
            ),
            SizedBox(width: gap),

            // Center writing canvas + bottom bar (123 | 空格)
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: Semantics(
                      identifier: 'handwriting_canvas',
                      label: '手写输入画布',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (details) =>
                            onStrokeStart(details.localPosition),
                        onPanUpdate: (details) =>
                            onStrokeUpdate(details.localPosition),
                        onPanEnd: (_) => onStrokeEnd(),
                        onPanCancel: onStrokeEnd,
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: palette.keyBackground,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: palette.border,
                              width: 0.8,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _HandwritingCanvasPainter(
                                      strokes: strokes,
                                      inkColor: inkColor,
                                      strokeWidth: strokeWidth,
                                      guideColor: palette.textSecondary
                                          .withOpacity(0.18),
                                      strokesRevision:
                                          repaintNotifier?.value ?? 0,
                                      repaint: repaintNotifier,
                                    ),
                                  ),
                                ),
                                if (strokes.isEmpty)
                                  Center(
                                    child: IgnorePointer(
                                      child: Text(
                                        hasModel ? '手写区 · 支持连笔/叠写' : '未加载手写字库',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: palette.textSecondary
                                              .withOpacity(0.5),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: metrics.rowGap),
                  Row(
                    children: [
                      Expanded(
                        flex: 10,
                        child: KeyCapButton(
                          semanticsId: 'key_symbols_toggle',
                          semanticsLabel: '符号与数字',
                          label: '123',
                          palette: palette,
                          height: keyH,
                          isAction: true,
                          fontSize: 14,
                          onTap: onSymbolsTap,
                        ),
                      ),
                      SizedBox(width: gap),
                      Expanded(
                        flex: 24,
                        child: KeyCapButton(
                          semanticsId: 'key_space',
                          semanticsLabel: hasPendingCandidates ? '确认首选' : '空格',
                          label: hasPendingCandidates ? '确认' : '空格',
                          palette: palette,
                          height: keyH,
                          fontSize: 15,
                          onTap: onSpaceTap,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(width: gap),

            // Right action column: 退格/撤笔, 重写/。, 123, 确定/换行
            SizedBox(
              width: rightWidth,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  KeyCapButton(
                    semanticsId: 'hw_key_backspace',
                    semanticsLabel: strokes.isNotEmpty ? '撤回一笔' : '退格',
                    label: strokes.isNotEmpty ? '撤笔' : '退格',
                    icon: strokes.isEmpty ? Icons.backspace_outlined : null,
                    palette: palette,
                    height: keyH,
                    isAction: true,
                    fontSize: strokes.isNotEmpty ? 14 : 18,
                    repeatOnHold: strokes.isEmpty,
                    onTap: onUndoOrBackspaceTap,
                  ),
                  KeyCapButton(
                    semanticsId: 'hw_key_clear',
                    semanticsLabel: strokes.isNotEmpty || hasPendingCandidates
                        ? '重写'
                        : '句号',
                    label: strokes.isNotEmpty || hasPendingCandidates
                        ? '重写'
                        : '。',
                    palette: palette,
                    height: keyH,
                    isAction: true,
                    fontSize: 14,
                    onTap: strokes.isNotEmpty || hasPendingCandidates
                        ? onClearTap
                        : () => onPunctuationTap('。'),
                  ),
                  KeyCapButton(
                    semanticsId: 'hw_key_comma',
                    semanticsLabel: '逗号',
                    label: '，',
                    palette: palette,
                    height: keyH,
                    isAction: true,
                    fontSize: 16,
                    onTap: () => onPunctuationTap('，'),
                  ),
                  KeyCapButton(
                    semanticsId: 'key_enter',
                    semanticsLabel: hasPendingCandidates ? '确定' : '换行',
                    label: hasPendingCandidates ? '确定' : '换行',
                    palette: palette,
                    height: keyH,
                    isAccent: true,
                    fontSize: 15,
                    onTap: onEnterTap,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HandwritingCanvasPainter extends CustomPainter {
  const _HandwritingCanvasPainter({
    required this.strokes,
    required this.inkColor,
    required this.strokeWidth,
    required this.guideColor,
    this.strokesRevision = 0,
    super.repaint,
  });

  final List<List<Offset>> strokes;
  final Color inkColor;
  final double strokeWidth;
  final Color guideColor;
  final int strokesRevision;

  @override
  void paint(Canvas canvas, Size size) {
    _paintMiZiGrid(canvas, size);

    final paint = Paint()
      ..color = inkColor
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final dotPaint = Paint()
      ..color = inkColor
      ..style = PaintingStyle.fill;

    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      if (stroke.length == 1) {
        canvas.drawCircle(stroke.first, strokeWidth * 0.55, dotPaint);
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (int i = 1; i < stroke.length - 1; i++) {
        final p0 = stroke[i];
        final p1 = stroke[i + 1];
        final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
        path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
      }
      path.lineTo(stroke.last.dx, stroke.last.dy);
      canvas.drawPath(path, paint);
    }
  }

  void _paintMiZiGrid(Canvas canvas, Size size) {
    final guidePaint = Paint()
      ..color = guideColor
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;

    _drawDashedLine(canvas, Offset(0, cy), Offset(size.width, cy), guidePaint);
    _drawDashedLine(canvas, Offset(cx, 0), Offset(cx, size.height), guidePaint);
    _drawDashedLine(
      canvas,
      Offset.zero,
      Offset(size.width, size.height),
      guidePaint,
    );
    _drawDashedLine(
      canvas,
      Offset(size.width, 0),
      Offset(0, size.height),
      guidePaint,
    );
  }

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    const dash = 5.0;
    const gap = 5.0;
    final delta = end - start;
    final total = delta.distance;
    if (total <= 0) return;
    final dir = delta / total;
    double dist = 0;
    while (dist < total) {
      final segEnd = (dist + dash).clamp(0.0, total);
      canvas.drawLine(start + dir * dist, start + dir * segEnd, paint);
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _HandwritingCanvasPainter oldDelegate) {
    return oldDelegate.inkColor != inkColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.guideColor != guideColor ||
        oldDelegate.strokesRevision != strokesRevision ||
        oldDelegate.strokes.length != strokes.length;
  }
}
