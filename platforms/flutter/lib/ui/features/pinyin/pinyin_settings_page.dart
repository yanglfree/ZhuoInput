import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../../domain/models/mobile_config.dart';
import '../../core/zhuo_theme.dart';
import '../../core/zhuo_ui_kit.dart';

/// Pinyin schema, touch default layout, Shuangpin keymap reference, and 12 fuzzy pairs.
class PinyinSettingsPage extends StatelessWidget {
  const PinyinSettingsPage({super.key, required this.repository});

  final ImeRepository repository;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) {
        final cfg = repository.config;
        final zhuo = context.zhuo;
        final activeFuzzyCount = FuzzyPairOption.all
            .where((pair) => (cfg.fuzzyFlags & pair.mask) != 0)
            .length;

        return SingleChildScrollView(
          child: ZhuoPageContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const ZhuoSectionHeader(
                  title: '默认触屏键盘布局',
                  subtitle: '切换冷启动及键盘默认展示模式',
                  icon: Icons.keyboard_alt_rounded,
                ),
                const SizedBox(height: ZhuoSpacing.md),
                _DefaultLayoutPicker(
                  selected: cfg.defaultLayout,
                  onSelected: (layout) {
                    if (layout != cfg.defaultLayout) {
                      repository.updateConfig(
                        cfg.copyWith(defaultLayout: layout),
                      );
                    }
                  },
                ),
                const ZhuoSectionGap(),
                const SizedBox(height: ZhuoSpacing.xs),
                ZhuoSectionHeader(
                  title: '拼音 / 双拼方案',
                  subtitle: '支持全拼智能整句与五种主流双拼方案',
                  icon: Icons.translate_rounded,
                  trailing: ZhuoStatusPill(
                    label: cfg.pinyinSchema.isShuangpin ? '双拼模式' : '全拼模式',
                    color: cfg.pinyinSchema.isShuangpin
                        ? zhuo.accent
                        : zhuo.brand,
                    showDot: false,
                  ),
                ),
                const SizedBox(height: ZhuoSpacing.md),
                ZhuoSurfaceCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _SchemaSelectorGrid(
                        selected: cfg.pinyinSchema,
                        onSelected: (next) {
                          if (next != cfg.pinyinSchema) {
                            repository.updateConfig(
                              cfg.copyWith(pinyinSchema: next),
                            );
                          }
                        },
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: cfg.pinyinSchema.isShuangpin
                            ? Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    Divider(
                                      height: 1,
                                      thickness: 0.5,
                                      color: zhuo.border,
                                    ),
                                    const SizedBox(height: 12),
                                    _ShuangpinQwertyTray(
                                      schemaName: cfg.pinyinSchema.displayName,
                                      hints: cfg.pinyinSchema.shuangpinKeyHints,
                                    ),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
                const ZhuoSectionGap(),
                const SizedBox(height: ZhuoSpacing.xs),
                ZhuoSectionHeader(
                  title: '模糊音设置 (12 组)',
                  subtitle: '兼容南方与方言常见平翘舌、前后鼻音拼写',
                  icon: Icons.hearing_rounded,
                  trailing: _FuzzyHeaderTrailing(
                    activeCount: activeFuzzyCount,
                    onClearAll: () {
                      repository.updateConfig(cfg.copyWith(fuzzyFlags: 0));
                    },
                  ),
                ),
                const SizedBox(height: ZhuoSpacing.md),
                _FuzzyMatrixCard(
                  fuzzyFlags: cfg.fuzzyFlags,
                  onToggle: (pair, enabled) {
                    final nextFlags = enabled
                        ? (cfg.fuzzyFlags | pair.mask)
                        : (cfg.fuzzyFlags & ~pair.mask);
                    repository.updateConfig(
                      cfg.copyWith(fuzzyFlags: nextFlags),
                    );
                  },
                ),
                const SizedBox(height: ZhuoSpacing.lg),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DefaultLayoutPicker extends StatelessWidget {
  const _DefaultLayoutPicker({
    required this.selected,
    required this.onSelected,
  });

  final SoftKeyboardLayout selected;
  final ValueChanged<SoftKeyboardLayout> onSelected;

  static String _labelFor(SoftKeyboardLayout layout) {
    switch (layout) {
      case SoftKeyboardLayout.qwerty:
        return '26键全键';
      case SoftKeyboardLayout.t9:
        return '9键九宫格';
      case SoftKeyboardLayout.handwriting:
        return '手写输入';
    }
  }

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < SoftKeyboardLayout.values.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: _LayoutVisualCard(
                layout: SoftKeyboardLayout.values[i],
                title: _labelFor(SoftKeyboardLayout.values[i]),
                selected: SoftKeyboardLayout.values[i] == selected,
                onTap: () => onSelected(SoftKeyboardLayout.values[i]),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LayoutVisualCard extends StatelessWidget {
  const _LayoutVisualCard({
    required this.layout,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final SoftKeyboardLayout layout;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final borderRadius = BorderRadius.circular(16);

    final shadows = isDark
        ? const <BoxShadow>[]
        : selected
        ? <BoxShadow>[
            BoxShadow(
              color: zhuo.brand.withOpacity(0.12),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ]
        : <BoxShadow>[
            BoxShadow(
              color: zhuo.shadow,
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ];

    return Semantics(
      identifier: 'layout_${layout.wireValue}',
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? zhuo.brandSoft : zhuo.surface,
          borderRadius: borderRadius,
          border: Border.all(
            color: selected ? zhuo.brand : zhuo.border,
            width: selected ? 1.5 : 1.0,
          ),
          boxShadow: shadows,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: borderRadius,
            child: Stack(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Container(
                        height: 48,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: selected
                              ? zhuo.surface.withOpacity(isDark ? 0.55 : 0.88)
                              : zhuo.surfaceRecessed.withOpacity(
                                  isDark ? 0.72 : 0.78,
                                ),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected
                                ? zhuo.brand.withOpacity(isDark ? 0.35 : 0.20)
                                : zhuo.border.withOpacity(0.8),
                            width: 0.75,
                          ),
                        ),
                        child: CustomPaint(
                          painter: _LayoutMiniaturePainter(
                            layout: layout,
                            selected: selected,
                            zhuo: zhuo,
                            isDark: isDark,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            title,
                            maxLines: 1,
                            softWrap: false,
                            style: textTheme.labelLarge?.copyWith(
                              fontSize: 13,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: selected ? zhuo.brand : zhuo.inkPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: selected ? 1.0 : 0.0,
                    child: Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: zhuo.brand,
                        shape: BoxShape.circle,
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: zhuo.brand.withOpacity(0.30),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 12,
                        color: isDark ? const Color(0xFF06131E) : Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LayoutMiniaturePainter extends CustomPainter {
  const _LayoutMiniaturePainter({
    required this.layout,
    required this.selected,
    required this.zhuo,
    required this.isDark,
  });

  final SoftKeyboardLayout layout;
  final bool selected;
  final ZhuoColors zhuo;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    switch (layout) {
      case SoftKeyboardLayout.qwerty:
        _paintQwerty(canvas, size);
      case SoftKeyboardLayout.t9:
        _paintT9(canvas, size);
      case SoftKeyboardLayout.handwriting:
        _paintHandwriting(canvas, size);
    }
  }

  void _paintQwerty(Canvas canvas, Size size) {
    final keyFill = Paint()
      ..color = selected
          ? zhuo.brand.withOpacity(isDark ? 0.34 : 0.22)
          : zhuo.inkTertiary.withOpacity(isDark ? 0.36 : 0.32);
    final accentFill = Paint()
      ..color = selected
          ? zhuo.accent
          : zhuo.inkSecondary.withOpacity(isDark ? 0.45 : 0.38);
    final spaceFill = Paint()
      ..color = selected
          ? zhuo.brand.withOpacity(isDark ? 0.58 : 0.46)
          : zhuo.inkTertiary.withOpacity(isDark ? 0.46 : 0.42);

    const rowCounts = <int>[10, 9, 7];
    const hGap = 2.0;
    const vGap = 2.5;
    final rowH = (size.height - vGap * 3) / 4;
    final unitW = (size.width - hGap * 9) / 10;

    for (int r = 0; r < rowCounts.length; r++) {
      final count = rowCounts[r];
      final y = r * (rowH + vGap);
      final rowW = count * unitW + (count - 1) * hGap;
      final startX = (size.width - rowW) / 2;

      if (r == 2) {
        final sideW = (startX - hGap * 1.4).clamp(3.0, unitW * 1.35);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, y, sideW, rowH),
            const Radius.circular(1.8),
          ),
          keyFill,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(size.width - sideW, y, sideW, rowH),
            const Radius.circular(1.8),
          ),
          keyFill,
        );
      }

      for (int c = 0; c < count; c++) {
        final x = startX + c * (unitW + hGap);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, unitW, rowH),
            const Radius.circular(1.8),
          ),
          keyFill,
        );
      }
    }

    // Bottom utility + spacebar + enter row.
    final bottomY = 3 * (rowH + vGap);
    final sideW = size.width * 0.20;
    final spaceX = sideW + hGap * 1.5;
    final spaceW = size.width - (sideW + hGap * 1.5) * 2;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, bottomY, sideW, rowH),
        const Radius.circular(2.0),
      ),
      keyFill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(spaceX, bottomY, spaceW, rowH),
        const Radius.circular(2.0),
      ),
      spaceFill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width - sideW, bottomY, sideW, rowH),
        const Radius.circular(2.0),
      ),
      accentFill,
    );
  }

  void _paintT9(Canvas canvas, Size size) {
    final tileFill = Paint()
      ..color = selected
          ? zhuo.brand.withOpacity(isDark ? 0.34 : 0.22)
          : zhuo.inkTertiary.withOpacity(isDark ? 0.36 : 0.32);
    final railFill = Paint()
      ..color = selected
          ? zhuo.brand.withOpacity(isDark ? 0.22 : 0.14)
          : zhuo.inkTertiary.withOpacity(isDark ? 0.24 : 0.22);
    final accentFill = Paint()
      ..color = selected
          ? zhuo.accent
          : zhuo.inkSecondary.withOpacity(isDark ? 0.48 : 0.40);

    const gap = 2.5;
    final sideW = size.width * 0.15;
    final gridLeft = sideW + gap;
    final gridWidth = size.width - (sideW + gap) * 2;
    final tileW = (gridWidth - gap * 2) / 3;
    final tileH = (size.height - gap * 2) / 3;

    // Left symbol rail.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, sideW, size.height),
        const Radius.circular(2.4),
      ),
      railFill,
    );

    // 3x3 T9 key grid.
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) {
        final x = gridLeft + c * (tileW + gap);
        final y = r * (tileH + gap);
        final isCenter = r == 1 && c == 1;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, tileW, tileH),
            const Radius.circular(2.4),
          ),
          isCenter && selected
              ? (Paint()..color = zhuo.brand.withOpacity(isDark ? 0.56 : 0.42))
              : tileFill,
        );
      }
    }

    // Right action column (backspace + enter).
    final rightX = size.width - sideW;
    final topActionH = tileH;
    final bottomActionY = tileH + gap;
    final bottomActionH = size.height - bottomActionY;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(rightX, 0, sideW, topActionH),
        const Radius.circular(2.4),
      ),
      railFill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(rightX, bottomActionY, sideW, bottomActionH),
        const Radius.circular(2.4),
      ),
      accentFill,
    );
  }

  void _paintHandwriting(Canvas canvas, Size size) {
    // Subtle calligraphy guide crosshairs.
    final guidePaint = Paint()
      ..color = zhuo.borderStrong.withOpacity(isDark ? 0.50 : 0.55)
      ..strokeWidth = 0.75
      ..style = PaintingStyle.stroke;

    final cx = size.width / 2;
    final cy = size.height / 2;
    canvas.drawLine(Offset(cx, 2), Offset(cx, size.height - 2), guidePaint);
    canvas.drawLine(Offset(4, cy), Offset(size.width - 4, cy), guidePaint);

    // Graceful calligraphic brush sweep.
    final strokePaint = Paint()
      ..color = selected ? zhuo.brand : zhuo.inkSecondary.withOpacity(0.75)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(size.width * 0.24, size.height * 0.24)
      ..cubicTo(
        size.width * 0.46,
        size.height * 0.14,
        size.width * 0.62,
        size.height * 0.26,
        size.width * 0.44,
        size.height * 0.48,
      )
      ..cubicTo(
        size.width * 0.28,
        size.height * 0.68,
        size.width * 0.56,
        size.height * 0.84,
        size.width * 0.78,
        size.height * 0.66,
      );
    canvas.drawPath(path, strokePaint);

    // Glacier-cyan pen tip accent dot.
    final tipPaint = Paint()
      ..color = selected ? zhuo.accent : zhuo.inkTertiary.withOpacity(0.75);
    canvas.drawCircle(
      Offset(size.width * 0.78, size.height * 0.66),
      2.2,
      tipPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _LayoutMiniaturePainter oldDelegate) {
    return oldDelegate.layout != layout ||
        oldDelegate.selected != selected ||
        oldDelegate.isDark != isDark ||
        oldDelegate.zhuo != zhuo;
  }
}

class _SchemaSelectorGrid extends StatelessWidget {
  const _SchemaSelectorGrid({required this.selected, required this.onSelected});

  final PinyinSchemaOption selected;
  final ValueChanged<PinyinSchemaOption> onSelected;

  static String _subtitleFor(PinyinSchemaOption schema) {
    switch (schema) {
      case PinyinSchemaOption.fullPinyin:
        return '最通用 · 智能整句';
      case PinyinSchemaOption.xiaohe:
        return '流行双拼 · 易上手';
      case PinyinSchemaOption.ziranma:
        return '老牌经典 · 均衡顺手';
      case PinyinSchemaOption.sogou:
        return '搜狗习惯 · 无缝迁移';
      case PinyinSchemaOption.microsoft:
        return '桌面兼容 · 微软布局';
      case PinyinSchemaOption.zhinengAbc:
        return '传统经典 · 智能ABC';
    }
  }

  @override
  Widget build(BuildContext context) {
    const items = PinyinSchemaOption.values;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520 ? 3 : 2;
        final rowCount = (items.length + columns - 1) ~/ columns;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int r = 0; r < rowCount; r++) ...[
              if (r > 0) const SizedBox(height: 8),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int c = 0; c < columns; c++) ...[
                      if (c > 0) const SizedBox(width: 8),
                      if (r * columns + c < items.length)
                        Expanded(
                          child: _SchemaOptionCard(
                            schema: items[r * columns + c],
                            subtitle: _subtitleFor(items[r * columns + c]),
                            selected: items[r * columns + c] == selected,
                            onTap: () => onSelected(items[r * columns + c]),
                          ),
                        )
                      else
                        const Spacer(),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _SchemaOptionCard extends StatelessWidget {
  const _SchemaOptionCard({
    required this.schema,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final PinyinSchemaOption schema;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final borderRadius = BorderRadius.circular(14);

    return Semantics(
      identifier: 'schema_${schema.wireValue}',
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected
              ? zhuo.brandSoft
              : zhuo.surfaceRecessed.withOpacity(isDark ? 0.50 : 0.45),
          borderRadius: borderRadius,
          border: Border.all(
            color: selected ? zhuo.brand : zhuo.border,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: borderRadius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          schema.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            fontSize: 14,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: selected ? zhuo.brand : zhuo.inkPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _RadioCheckIndicator(selected: selected),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      height: 1.3,
                      color: selected
                          ? zhuo.brand.withOpacity(isDark ? 0.85 : 0.78)
                          : zhuo.inkSecondary,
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

class _RadioCheckIndicator extends StatelessWidget {
  const _RadioCheckIndicator({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? zhuo.brand : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? zhuo.brand : zhuo.borderStrong,
          width: 1.5,
        ),
      ),
      child: selected
          ? Icon(
              Icons.check_rounded,
              size: 12,
              color: isDark ? const Color(0xFF06131E) : Colors.white,
            )
          : null,
    );
  }
}

class _ShuangpinQwertyTray extends StatelessWidget {
  const _ShuangpinQwertyTray({required this.schemaName, required this.hints});

  final String schemaName;
  final Map<String, String> hints;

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

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: Text(
                '$schemaName键位速查',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleSmall?.copyWith(color: zhuo.inkPrimary),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: zhuo.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: zhuo.accent.withOpacity(isDark ? 0.42 : 0.28),
                    width: 0.75,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: zhuo.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '双功能键',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: zhuo.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(5, 8, 5, 8),
          decoration: BoxDecoration(
            color: zhuo.surfaceRecessed.withOpacity(isDark ? 0.78 : 0.72),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: zhuo.border, width: 1),
          ),
          child: Column(
            children: <Widget>[
              _buildRow(keys: _row1, sideFlex: 0),
              const SizedBox(height: 5),
              _buildRow(keys: _row2, sideFlex: 1),
              const SizedBox(height: 5),
              _buildRow(keys: _row3, sideFlex: 3),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRow({required List<String> keys, required int sideFlex}) {
    return Row(
      children: <Widget>[
        if (sideFlex > 0) Spacer(flex: sideFlex),
        for (final key in keys)
          Expanded(
            flex: 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1.5),
              child: _ShuangpinKeyCap(
                letter: key.toUpperCase(),
                hint: hints[key] ?? '',
              ),
            ),
          ),
        if (sideFlex > 0) Spacer(flex: sideFlex),
      ],
    );
  }
}

class _ShuangpinKeyCap extends StatelessWidget {
  const _ShuangpinKeyCap({required this.letter, required this.hint});

  final String letter;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDualRole = hint.contains('/');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
      decoration: BoxDecoration(
        color: isDualRole ? zhuo.accentSoft : zhuo.surface,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: isDualRole
              ? zhuo.accent.withOpacity(isDark ? 0.55 : 0.42)
              : zhuo.borderStrong.withOpacity(isDark ? 0.65 : 0.85),
          width: isDualRole ? 1.0 : 0.75,
        ),
        boxShadow: isDark
            ? const <BoxShadow>[]
            : <BoxShadow>[
                BoxShadow(
                  color: const Color(0xFF0F172A).withOpacity(0.05),
                  blurRadius: 1,
                  offset: const Offset(0, 1),
                ),
              ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              letter,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 12,
                height: 1.15,
                fontWeight: FontWeight.w700,
                color: isDualRole ? zhuo.accent : zhuo.inkPrimary,
              ),
            ),
          ),
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              hint,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 9.5,
                height: 1.15,
                fontWeight: isDualRole ? FontWeight.w600 : FontWeight.w500,
                color: isDualRole ? zhuo.accent : zhuo.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FuzzyHeaderTrailing extends StatelessWidget {
  const _FuzzyHeaderTrailing({
    required this.activeCount,
    required this.onClearAll,
  });

  final int activeCount;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final width = MediaQuery.sizeOf(context).width;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final stackVertically = width < 440 || textScale > 1.15;

    final statusPill = ZhuoStatusPill(
      label: activeCount > 0 ? '已开启 $activeCount/12' : '未开启',
      color: activeCount > 0 ? zhuo.brand : zhuo.inkTertiary,
      showDot: activeCount > 0,
    );

    if (activeCount == 0) {
      return statusPill;
    }

    final clearButton = TextButton(
      onPressed: onClearAll,
      style: TextButton.styleFrom(
        foregroundColor: zhuo.inkSecondary,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      child: const Text('全部关闭'),
    );

    if (stackVertically) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[statusPill, const SizedBox(height: 2), clearButton],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[statusPill, const SizedBox(width: 4), clearButton],
    );
  }
}

class _FuzzyMatrixCard extends StatelessWidget {
  const _FuzzyMatrixCard({required this.fuzzyFlags, required this.onToggle});

  final int fuzzyFlags;
  final void Function(FuzzyPairOption pair, bool enabled) onToggle;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final initialPairs = FuzzyPairOption.all
        .where((pair) => pair.bit < 7)
        .toList(growable: false);
    final finalPairs = FuzzyPairOption.all
        .where((pair) => pair.bit >= 7)
        .toList(growable: false);

    final activeInitials = initialPairs
        .where((pair) => (fuzzyFlags & pair.mask) != 0)
        .length;
    final activeFinals = finalPairs
        .where((pair) => (fuzzyFlags & pair.mask) != 0)
        .length;

    return ZhuoSurfaceCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _FuzzySubsectionHeader(
            title: '声母模糊',
            accentColor: zhuo.brand,
            activeCount: activeInitials,
            totalCount: initialPairs.length,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final pair in initialPairs)
                _FuzzyPairPill(
                  pair: pair,
                  selected: (fuzzyFlags & pair.mask) != 0,
                  onTap: () => onToggle(pair, (fuzzyFlags & pair.mask) == 0),
                ),
            ],
          ),
          Divider(height: 26, thickness: 0.5, color: zhuo.border),
          _FuzzySubsectionHeader(
            title: '韵母模糊',
            accentColor: zhuo.accent,
            activeCount: activeFinals,
            totalCount: finalPairs.length,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final pair in finalPairs)
                _FuzzyPairPill(
                  pair: pair,
                  selected: (fuzzyFlags & pair.mask) != 0,
                  onTap: () => onToggle(pair, (fuzzyFlags & pair.mask) == 0),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FuzzySubsectionHeader extends StatelessWidget {
  const _FuzzySubsectionHeader({
    required this.title,
    required this.accentColor,
    required this.activeCount,
    required this.totalCount,
  });

  final String title;
  final Color accentColor;
  final int activeCount;
  final int totalCount;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: <Widget>[
        Container(
          width: 3,
          height: 13,
          decoration: BoxDecoration(
            color: accentColor,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelLarge?.copyWith(
              fontSize: 13,
              color: zhuo.inkPrimary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$activeCount/$totalCount',
          style: ZhuoTheme.tabular(
            TextStyle(
              fontSize: 12,
              fontWeight: activeCount > 0 ? FontWeight.w700 : FontWeight.w500,
              color: activeCount > 0 ? accentColor : zhuo.inkTertiary,
            ),
          ),
        ),
      ],
    );
  }
}

class _FuzzyPairPill extends StatelessWidget {
  const _FuzzyPairPill({
    required this.pair,
    required this.selected,
    required this.onTap,
  });

  final FuzzyPairOption pair;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderRadius = BorderRadius.circular(11);

    return Semantics(
      identifier: 'fuzzy_${pair.bit}',
      toggled: selected,
      button: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected
              ? zhuo.brandSoft
              : zhuo.surfaceRecessed.withOpacity(isDark ? 0.62 : 0.56),
          borderRadius: borderRadius,
          border: Border.all(
            color: selected ? zhuo.brand : zhuo.border,
            width: selected ? 1.35 : 1.0,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: borderRadius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: selected
                          ? zhuo.brand
                          : zhuo.borderStrong.withOpacity(isDark ? 0.85 : 0.9),
                      shape: BoxShape.circle,
                      boxShadow: selected
                          ? <BoxShadow>[
                              BoxShadow(
                                color: zhuo.brand.withOpacity(0.38),
                                blurRadius: 4,
                              ),
                            ]
                          : const <BoxShadow>[],
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    pair.label,
                    style: ZhuoTheme.tabular(
                      TextStyle(
                        fontSize: 12.5,
                        height: 1.15,
                        letterSpacing: 0.15,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        fontFamilyFallback: const <String>[
                          'SF Mono',
                          'Menlo',
                          'monospace',
                        ],
                        color: selected ? zhuo.brand : zhuo.inkPrimary,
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
