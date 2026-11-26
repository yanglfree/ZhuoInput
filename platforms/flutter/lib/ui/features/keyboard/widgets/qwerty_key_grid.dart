import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../../domain/models/mobile_config.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';
import 'key_cap_button.dart';

/// 26-key QWERTY touch layout with Shuangpin key legends, Shift/CapsLock, and Space caret scrub.
class QwertyKeyGrid extends StatefulWidget {
  const QwertyKeyGrid({
    super.key,
    required this.palette,
    required this.metrics,
    required this.schema,
    required this.shiftState,
    required this.isComposing,
    required this.isChineseMode,
    required this.enablePopup,
    required this.onLetterTap,
    required this.onShiftTap,
    required this.onBackspaceTap,
    required this.onSpaceTap,
    required this.onEnterTap,
    required this.onSymbolsTap,
    required this.onCommaOrApostropheTap,
    required this.onDotTap,
    required this.onSpaceSwipeDelta,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final PinyinSchemaOption schema;
  final ShiftState shiftState;
  final bool isComposing;
  final bool isChineseMode;
  final bool enablePopup;
  final ValueChanged<String> onLetterTap;
  final VoidCallback onShiftTap;
  final VoidCallback onBackspaceTap;
  final VoidCallback onSpaceTap;
  final VoidCallback onEnterTap;
  final VoidCallback onSymbolsTap;
  final VoidCallback onCommaOrApostropheTap;
  final VoidCallback onDotTap;
  final ValueChanged<int> onSpaceSwipeDelta;

  @override
  State<QwertyKeyGrid> createState() => _QwertyKeyGridState();
}

class _QwertyKeyGridState extends State<QwertyKeyGrid> {
  static const List<String> _row1 = <String>[
    'q',
    'w',
    'e',
    'r',
    't',
    'y',
    'u',
    'i',
    'o',
    'p',
  ];
  static const List<String> _row2 = <String>[
    'a',
    's',
    'd',
    'f',
    'g',
    'h',
    'j',
    'k',
    'l',
  ];
  static const List<String> _row3 = <String>['z', 'x', 'c', 'v', 'b', 'n', 'm'];

  double _spaceDragAccumulator = 0.0;

  @override
  Widget build(BuildContext context) {
    final hints = widget.schema.shuangpinKeyHints;
    final showUpper =
        widget.shiftState != ShiftState.off || !widget.isChineseMode;
    final gap = widget.metrics.keyGap;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.metrics.horizontalPadding,
        vertical: 4,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildLetterRow(_row1, hints, showUpper, gap),
          SizedBox(height: widget.metrics.rowGap),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: widget.metrics.isCompactWidth ? 12 : 16,
            ),
            child: _buildLetterRow(_row2, hints, showUpper, gap),
          ),
          SizedBox(height: widget.metrics.rowGap),
          Row(
            children: [
              Expanded(
                flex: 15,
                child: KeyCapButton(
                  semanticsId: 'key_shift',
                  semanticsLabel: widget.shiftState == ShiftState.capsLock
                      ? '大写锁定'
                      : 'Shift',
                  label: 'Shift',
                  icon: widget.shiftState == ShiftState.capsLock
                      ? Icons.keyboard_capslock_rounded
                      : (widget.shiftState == ShiftState.shifted
                            ? Icons.arrow_upward_rounded
                            : Icons.north_rounded),
                  palette: widget.palette,
                  height: widget.metrics.keyHeight,
                  isAction: true,
                  isAccent: widget.shiftState != ShiftState.off,
                  fontSize: widget.metrics.keyFontSize,
                  onTap: widget.onShiftTap,
                ),
              ),
              SizedBox(width: gap),
              ..._row3.expand((letter) sync* {
                yield Expanded(
                  flex: 10,
                  child: KeyCapButton(
                    semanticsId: 'key_$letter',
                    semanticsLabel: showUpper ? letter.toUpperCase() : letter,
                    label: showUpper ? letter.toUpperCase() : letter,
                    subLabel: hints[letter],
                    palette: widget.palette,
                    height: widget.metrics.keyHeight,
                    fontSize: widget.metrics.keyFontSize,
                    subLabelFontSize: widget.metrics.subLabelFontSize,
                    enablePopup: widget.enablePopup,
                    onTap: () => widget.onLetterTap(letter),
                  ),
                );
                yield SizedBox(width: gap);
              }),
              Expanded(
                flex: 15,
                child: KeyCapButton(
                  semanticsId: 'key_backspace',
                  semanticsLabel: '退格',
                  label: '退格',
                  icon: Icons.backspace_outlined,
                  palette: widget.palette,
                  height: widget.metrics.keyHeight,
                  isAction: true,
                  fontSize: widget.metrics.keyFontSize,
                  repeatOnHold: true,
                  onTap: widget.onBackspaceTap,
                ),
              ),
            ],
          ),
          SizedBox(height: widget.metrics.rowGap),
          Row(
            children: [
              Expanded(
                flex: 16,
                child: KeyCapButton(
                  semanticsId: 'key_symbols_toggle',
                  semanticsLabel: '符号与数字',
                  label: '123',
                  palette: widget.palette,
                  height: widget.metrics.keyHeight,
                  isAction: true,
                  fontSize: 15,
                  onTap: widget.onSymbolsTap,
                ),
              ),
              SizedBox(width: gap),
              Expanded(
                flex: 12,
                child: KeyCapButton(
                  semanticsId: 'key_comma_or_split',
                  semanticsLabel: widget.isComposing ? '分词符' : '逗号',
                  label: widget.isComposing
                      ? '分词'
                      : (widget.isChineseMode ? '，' : ','),
                  palette: widget.palette,
                  height: widget.metrics.keyHeight,
                  isAction: true,
                  fontSize: 15,
                  onTap: widget.onCommaOrApostropheTap,
                ),
              ),
              SizedBox(width: gap),
              Expanded(
                flex: 40,
                child: GestureDetector(
                  onHorizontalDragUpdate: (details) {
                    _spaceDragAccumulator += details.delta.dx;
                    if (_spaceDragAccumulator.abs() >= 18) {
                      final steps = (_spaceDragAccumulator / 18).truncate();
                      _spaceDragAccumulator -= steps * 18;
                      widget.onSpaceSwipeDelta(steps);
                    }
                  },
                  onHorizontalDragEnd: (_) => _spaceDragAccumulator = 0.0,
                  child: KeyCapButton(
                    semanticsId: 'key_space',
                    semanticsLabel: widget.isComposing ? '选词空格' : '空格',
                    label: widget.isComposing
                        ? '确认首选'
                        : (widget.isChineseMode ? '卓输入法' : 'Space'),
                    palette: widget.palette,
                    height: widget.metrics.keyHeight,
                    fontSize: 14,
                    onTap: widget.onSpaceTap,
                  ),
                ),
              ),
              SizedBox(width: gap),
              Expanded(
                flex: 12,
                child: KeyCapButton(
                  semanticsId: 'key_dot',
                  semanticsLabel: widget.isChineseMode ? '句号' : '点',
                  label: widget.isChineseMode ? '。' : '.',
                  palette: widget.palette,
                  height: widget.metrics.keyHeight,
                  isAction: true,
                  fontSize: 16,
                  onTap: widget.onDotTap,
                ),
              ),
              SizedBox(width: gap),
              Expanded(
                flex: 20,
                child: KeyCapButton(
                  semanticsId: 'key_enter',
                  semanticsLabel: widget.isComposing ? '英文上屏' : '换行',
                  label: widget.isComposing ? '英文' : '换行',
                  palette: widget.palette,
                  height: widget.metrics.keyHeight,
                  isAccent: true,
                  fontSize: 15,
                  onTap: widget.onEnterTap,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLetterRow(
    List<String> keys,
    Map<String, String> hints,
    bool showUpper,
    double gap,
  ) {
    return Row(
      children: [
        for (int i = 0; i < keys.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(
            child: KeyCapButton(
              semanticsId: 'key_${keys[i]}',
              semanticsLabel: showUpper ? keys[i].toUpperCase() : keys[i],
              label: showUpper ? keys[i].toUpperCase() : keys[i],
              subLabel: hints[keys[i]],
              palette: widget.palette,
              height: widget.metrics.keyHeight,
              fontSize: widget.metrics.keyFontSize,
              subLabelFontSize: widget.metrics.subLabelFontSize,
              enablePopup: widget.enablePopup,
              onTap: () => widget.onLetterTap(keys[i]),
            ),
          ),
        ],
      ],
    );
  }
}
