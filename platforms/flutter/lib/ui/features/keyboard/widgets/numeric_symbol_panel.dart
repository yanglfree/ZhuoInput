import 'package:flutter/material.dart';

import '../../../../domain/models/ime_models.dart';
import '../../../core/responsive_metrics.dart';
import '../../../core/zhuo_theme.dart';
import 'key_cap_button.dart';

/// Numeric keypad + categorized symbols panel (`123` mode).
class NumericSymbolPanel extends StatelessWidget {
  const NumericSymbolPanel({
    super.key,
    required this.palette,
    required this.metrics,
    required this.category,
    required this.onSelectCategory,
    required this.onSymbolTap,
    required this.onBackspaceTap,
    required this.onSpaceTap,
    required this.onEnterTap,
    required this.onReturnLetters,
  });

  final KeyboardPalette palette;
  final KeyboardLayoutMetrics metrics;
  final SymbolCategory category;
  final ValueChanged<SymbolCategory> onSelectCategory;
  final ValueChanged<String> onSymbolTap;
  final VoidCallback onBackspaceTap;
  final VoidCallback onSpaceTap;
  final VoidCallback onEnterTap;
  final VoidCallback onReturnLetters;

  static const Map<SymbolCategory, List<String>> _symbolGroups =
      <SymbolCategory, List<String>>{
        SymbolCategory.common: <String>[
          '，',
          '。',
          '？',
          '！',
          '、',
          '：',
          '；',
          '“',
          '”',
          '（',
          '）',
          '—',
          '…',
          '·',
          '@',
          '#',
        ],
        SymbolCategory.chinese: <String>[
          '《',
          '》',
          '「',
          '」',
          '『',
          '』',
          '【',
          '】',
          '〔',
          '〕',
          '～',
          '￥',
          '·',
          '—',
          '‘',
          '’',
        ],
        SymbolCategory.english: <String>[
          ',',
          '.',
          '?',
          '!',
          ':',
          ';',
          '"',
          "'",
          '(',
          ')',
          '[',
          ']',
          '{',
          '}',
          '/',
          '\\',
          '_',
          '-',
          '&',
          '%',
        ],
        SymbolCategory.math: <String>[
          '+',
          '-',
          '*',
          '/',
          '=',
          '±',
          '×',
          '÷',
          '≈',
          '≠',
          '≤',
          '≥',
          '%',
          '°',
          '√',
          'π',
        ],
      };

  @override
  Widget build(BuildContext context) {
    final gap = metrics.keyGap;
    final keyH = metrics.keyHeight;
    final symbols =
        _symbolGroups[category] ?? _symbolGroups[SymbolCategory.common]!;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: metrics.horizontalPadding,
        vertical: 4,
      ),
      child: SizedBox(
        height: metrics.keyDeckHeight - 8,
        child: Column(
          children: [
            SizedBox(
              height: 30,
              child: Row(
                children: [
                  Expanded(
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final cat in SymbolCategory.values) ...[
                          ChoiceChip(
                            label: Text(
                              cat.label,
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: cat == category,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => onSelectCategory(cat),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Row(
                children: [
                  // Left quick symbol grid
                  SizedBox(
                    width: metrics.isCompactWidth ? 96 : 112,
                    child: GridView.builder(
                      itemCount: symbols.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 4,
                            mainAxisSpacing: 4,
                            mainAxisExtent: 34,
                          ),
                      itemBuilder: (_, idx) {
                        final sym = symbols[idx];
                        return KeyCapButton(
                          semanticsId: 'sym_$idx',
                          semanticsLabel: sym,
                          label: sym,
                          palette: palette,
                          height: 34,
                          isAction: true,
                          fontSize: 15,
                          onTap: () => onSymbolTap(sym),
                        );
                      },
                    ),
                  ),
                  SizedBox(width: gap),
                  // Right numeric keypad
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _digitRow(
                          const <String>['1', '2', '3'],
                          gap,
                          keyH * 0.85,
                        ),
                        _digitRow(
                          const <String>['4', '5', '6'],
                          gap,
                          keyH * 0.85,
                        ),
                        _digitRow(
                          const <String>['7', '8', '9'],
                          gap,
                          keyH * 0.85,
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: KeyCapButton(
                                semanticsId: 'num_return',
                                semanticsLabel: '返回拼音键盘',
                                label: '返回',
                                palette: palette,
                                height: keyH * 0.85,
                                isAction: true,
                                fontSize: 14,
                                onTap: onReturnLetters,
                              ),
                            ),
                            SizedBox(width: gap),
                            Expanded(
                              child: KeyCapButton(
                                semanticsId: 'num_0',
                                semanticsLabel: '0',
                                label: '0',
                                palette: palette,
                                height: keyH * 0.85,
                                fontSize: 17,
                                onTap: () => onSymbolTap('0'),
                              ),
                            ),
                            SizedBox(width: gap),
                            Expanded(
                              child: KeyCapButton(
                                semanticsId: 'num_dot',
                                semanticsLabel: '.',
                                label: '.',
                                palette: palette,
                                height: keyH * 0.85,
                                fontSize: 17,
                                onTap: () => onSymbolTap('.'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: gap),
                  // Far-right action column
                  SizedBox(
                    width: metrics.isCompactWidth ? 56 : 64,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        KeyCapButton(
                          semanticsId: 'num_backspace',
                          semanticsLabel: '退格',
                          label: '退格',
                          icon: Icons.backspace_outlined,
                          palette: palette,
                          height: keyH * 0.85,
                          isAction: true,
                          fontSize: 17,
                          repeatOnHold: true,
                          onTap: onBackspaceTap,
                        ),
                        KeyCapButton(
                          semanticsId: 'num_space',
                          semanticsLabel: '空格',
                          label: '空格',
                          palette: palette,
                          height: keyH * 0.85,
                          isAction: true,
                          fontSize: 14,
                          onTap: onSpaceTap,
                        ),
                        KeyCapButton(
                          semanticsId: 'num_enter',
                          semanticsLabel: '换行',
                          label: '换行',
                          palette: palette,
                          height: (keyH * 0.85) * 1.9,
                          isAccent: true,
                          fontSize: 14,
                          onTap: onEnterTap,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _digitRow(List<String> digits, double gap, double height) {
    return Row(
      children: [
        for (int i = 0; i < digits.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(
            child: KeyCapButton(
              semanticsId: 'num_${digits[i]}',
              semanticsLabel: digits[i],
              label: digits[i],
              palette: palette,
              height: height,
              fontSize: 17,
              onTap: () => onSymbolTap(digits[i]),
            ),
          ),
        ],
      ],
    );
  }
}
