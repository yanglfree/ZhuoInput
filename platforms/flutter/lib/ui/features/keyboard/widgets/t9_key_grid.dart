import 'package:flutter/material.dart';

import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';
import 'key_cap_button.dart';

class _T9Cell {
  const _T9Cell(this.digit, this.letters);
  final String digit;
  final String letters;
}

/// 9-key T9 touch layout with left syllable-filter rail, 3x3 digit grid, and right action rail.
class T9KeyGrid extends StatelessWidget {
  const T9KeyGrid({
    super.key,
    required this.palette,
    required this.metrics,
    required this.isComposing,
    required this.isChineseMode,
    required this.t9Syllables,
    required this.activeSyllable,
    required this.onDigitTap,
    required this.onSyllableTap,
    required this.onPunctuationTap,
    required this.onApostropheTap,
    required this.onBackspaceTap,
    required this.onClearTap,
    required this.onSpaceTap,
    required this.onEnterTap,
    required this.onSymbolsTap,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final bool isComposing;
  final bool isChineseMode;
  final List<String> t9Syllables;
  final String? activeSyllable;
  final ValueChanged<String> onDigitTap;
  final ValueChanged<String> onSyllableTap;
  final ValueChanged<String> onPunctuationTap;
  final VoidCallback onApostropheTap;
  final VoidCallback onBackspaceTap;
  final VoidCallback onClearTap;
  final VoidCallback onSpaceTap;
  final VoidCallback onEnterTap;
  final VoidCallback onSymbolsTap;

  static const List<List<_T9Cell>> _rows = <List<_T9Cell>>[
    <_T9Cell>[_T9Cell('1', '分词'), _T9Cell('2', 'ABC'), _T9Cell('3', 'DEF')],
    <_T9Cell>[_T9Cell('4', 'GHI'), _T9Cell('5', 'JKL'), _T9Cell('6', 'MNO')],
    <_T9Cell>[_T9Cell('7', 'PQRS'), _T9Cell('8', 'TUV'), _T9Cell('9', 'WXYZ')],
  ];

  static const List<String> _idlePuncts = <String>[
    '，',
    '。',
    '？',
    '！',
    '、',
    '：',
  ];

  @override
  Widget build(BuildContext context) {
    final gap = metrics.keyGap;
    final deckHeight = metrics.keyDeckHeight - 8;
    final keyH = metrics.keyHeight;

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
            // Left rail: T9 syllable choices when composing, quick punctuation when idle.
            SizedBox(
              width: metrics.isCompactWidth ? 56 : 64,
              child: Container(
                decoration: BoxDecoration(
                  color: palette.actionKeyBackground.withOpacity(0.55),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: palette.border, width: 0.7),
                ),
                child: isComposing
                    ? _buildSyllableRail()
                    : _buildPunctuationRail(),
              ),
            ),
            SizedBox(width: gap),

            // Center 3x3 digit grid + bottom row (123 / 空格 / 符号)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final row in _rows)
                    Row(
                      children: [
                        for (int i = 0; i < row.length; i++) ...[
                          if (i > 0) SizedBox(width: gap),
                          Expanded(
                            child: KeyCapButton(
                              semanticsId: 't9_key_${row[i].digit}',
                              semanticsLabel:
                                  '${row[i].digit} ${row[i].letters}',
                              label: row[i].digit == '1'
                                  ? (isComposing ? '分词' : '@#')
                                  : row[i].letters,
                              subLabel: row[i].digit == '1'
                                  ? '1'
                                  : row[i].digit,
                              palette: palette,
                              height: keyH,
                              fontSize: row[i].digit == '1' ? 14 : 16,
                              subLabelFontSize: 10,
                              onTap: () {
                                if (row[i].digit == '1') {
                                  if (isComposing) {
                                    onApostropheTap();
                                  } else {
                                    onSymbolsTap();
                                  }
                                } else {
                                  onDigitTap(row[i].digit);
                                }
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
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
                        flex: 22,
                        child: KeyCapButton(
                          semanticsId: 'key_space',
                          semanticsLabel: isComposing ? '确认首选' : '空格',
                          label: isComposing ? '确认' : '空格',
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

            // Right rail: Backspace, Clear/Reselect, Apostrophe, Enter
            SizedBox(
              width: metrics.isCompactWidth ? 60 : 70,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  KeyCapButton(
                    semanticsId: 'key_backspace',
                    semanticsLabel: '退格',
                    label: '退格',
                    icon: Icons.backspace_outlined,
                    palette: palette,
                    height: keyH,
                    isAction: true,
                    fontSize: 18,
                    repeatOnHold: true,
                    onTap: onBackspaceTap,
                  ),
                  KeyCapButton(
                    semanticsId: 't9_key_clear',
                    semanticsLabel: '重输',
                    label: '重输',
                    palette: palette,
                    height: keyH,
                    isAction: true,
                    fontSize: 14,
                    onTap: onClearTap,
                  ),
                  KeyCapButton(
                    semanticsId: 't9_key_split',
                    semanticsLabel: '分词',
                    label: "分词 '",
                    palette: palette,
                    height: keyH,
                    isAction: true,
                    fontSize: 13,
                    onTap: onApostropheTap,
                  ),
                  KeyCapButton(
                    semanticsId: 'key_enter',
                    semanticsLabel: isComposing ? '英文' : '换行',
                    label: isComposing ? '英文' : '换行',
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

  Widget _buildSyllableRail() {
    if (t9Syllables.isEmpty) {
      return Center(
        child: Text(
          '拼音',
          style: TextStyle(fontSize: 12, color: palette.textSecondary),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(4),
      itemCount: t9Syllables.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, idx) {
        final syl = t9Syllables[idx];
        final selected = syl == activeSyllable;
        return Semantics(
          button: true,
          identifier: 't9_syl_$syl',
          label: '筛选音节 $syl',
          onTap: () => onSyllableTap(syl),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => onSyllableTap(syl),
            child: Container(
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? palette.accent : palette.keyBackground,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: selected ? palette.accent : palette.border,
                  width: 0.6,
                ),
              ),
              child: Text(
                syl,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? palette.accentText : palette.textPrimary,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPunctuationRail() {
    return ListView.separated(
      padding: const EdgeInsets.all(4),
      itemCount: _idlePuncts.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, idx) {
        final p = _idlePuncts[idx];
        return Semantics(
          button: true,
          identifier: 't9_punct_$idx',
          label: p,
          onTap: () => onPunctuationTap(p),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => onPunctuationTap(p),
            child: Container(
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.keyBackground,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                p,
                style: TextStyle(fontSize: 15, color: palette.textPrimary),
              ),
            ),
          ),
        );
      },
    );
  }
}
