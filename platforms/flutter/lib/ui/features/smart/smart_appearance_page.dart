import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../../domain/models/mobile_config.dart';
import '../../core/zhuo_theme.dart';
import '../../core/zhuo_ui_kit.dart';

/// Smart input features, visual keyboard theme studio, tactile settings, and handwriting studio.
class SmartAppearancePage extends StatelessWidget {
  const SmartAppearancePage({super.key, required this.repository});

  final ImeRepository repository;

  static const List<(int, String)> _autoCommitOptions = <(int, String)>[
    (650, '快 0.65s'),
    (950, '适中 0.95s'),
    (1350, '慢 1.35s'),
    (0, '关闭叠写'),
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) {
        final cfg = repository.config;
        final zhuo = context.zhuo;
        final brightness = Theme.of(context).brightness;
        final isDark = brightness == Brightness.dark;
        final resolvedInkColor = _resolveInkPreviewColor(
          cfg.handwritingInkColor,
          zhuo,
          isDark,
        );

        return SingleChildScrollView(
          child: ZhuoPageContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 1. Visual Keyboard Theme Gallery & Tactile Feel
                ZhuoSectionHeader(
                  title: '键盘外观与手感',
                  subtitle: '主题皮肤、候选排版与触觉反馈',
                  icon: Icons.palette_outlined,
                  iconColor: zhuo.brand,
                ),
                const SizedBox(height: ZhuoSpacing.md),
                _ThemeGalleryGrid(
                  selectedPreset: cfg.candidateTheme,
                  onSelect: (preset) => repository.updateConfig(
                    cfg.copyWith(candidateTheme: preset),
                  ),
                ),
                const SizedBox(height: ZhuoSpacing.md),
                ZhuoGroupedList(
                  dividerIndent: 60,
                  children: <Widget>[
                    _CandidateCountRow(
                      pageSize: cfg.pageSize,
                      onChanged: (next) =>
                          repository.updateConfig(cfg.copyWith(pageSize: next)),
                    ),
                    _SliderSettingRow(
                      icon: Icons.height_rounded,
                      iconColor: zhuo.accent,
                      title: '键盘高度缩放',
                      subtitle: '调节按键区域纵向高度比例',
                      valueLabel: '${(cfg.keyboardHeightScale * 100).round()}%',
                      minLabel: '85%',
                      maxLabel: '125%',
                      value: cfg.keyboardHeightScale,
                      min: 0.85,
                      max: 1.25,
                      divisions: 8,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(keyboardHeightScale: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.vibration_rounded,
                      iconColor: zhuo.brand,
                      title: '按键触觉反馈',
                      subtitle: '打字时提供轻柔震动反馈 (Haptics)',
                      value: cfg.enableHaptics,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableHaptics: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.bubble_chart_outlined,
                      iconColor: zhuo.accent,
                      title: '按键放大气泡',
                      subtitle: '按下字符键时弹出放大预览',
                      value: cfg.enableKeyPopup,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableKeyPopup: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.badge_outlined,
                      iconColor: zhuo.success,
                      title: '状态切换徽标',
                      subtitle: '切换中英或简繁时显示轻提示',
                      value: cfg.showHudBadge,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(showHudBadge: val),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: ZhuoSpacing.xl),

                // 2. Smart Engine Features
                ZhuoSectionHeader(
                  title: '智能输入引擎特性',
                  subtitle: '离线引擎的智能纠错、缩写与扩展能力',
                  icon: Icons.auto_awesome_outlined,
                  iconColor: zhuo.accent,
                ),
                const SizedBox(height: ZhuoSpacing.md),
                ZhuoGroupedList(
                  dividerIndent: 60,
                  children: <Widget>[
                    ZhuoSwitchRow(
                      icon: Icons.translate_rounded,
                      iconColor: zhuo.brand,
                      title: '繁体中文输出',
                      subtitle: 'OpenCC 词组级智能消歧',
                      value: cfg.isTraditional,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(
                          charset: val ? 'traditional' : 'simplified',
                        ),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.pin_outlined,
                      iconColor: zhuo.accent,
                      title: '智能数字标点',
                      subtitle: '3.14、14:30 等场景自动保持半角',
                      value: cfg.smartNumericPunct,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(smartNumericPunct: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.bolt_rounded,
                      iconColor: zhuo.warning,
                      title: '简拼与超级简拼',
                      subtitle: '支持 nh、zhsrmghg 等首字母连打',
                      value: cfg.enableAbbrevPinyin,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableAbbrevPinyin: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.spellcheck_rounded,
                      iconColor: zhuo.success,
                      title: '智能拼写纠错',
                      subtitle: '自动修正按键误触（如 ygno → 用）',
                      value: cfg.enableTypoCorrection,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableTypoCorrection: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.calculate_outlined,
                      iconColor: zhuo.brand,
                      title: 'v 模式扩展',
                      subtitle: '算式计算、大写金额与英文直通',
                      value: cfg.enableVMode,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableVMode: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.schedule_rounded,
                      iconColor: zhuo.accent,
                      title: '动态日期时间宏',
                      subtitle: '输入 rq / sj / xq 快速展开时间',
                      value: cfg.enableMacros,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableMacros: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.abc_rounded,
                      iconColor: zhuo.brand,
                      title: '英文候选与联想',
                      subtitle: '输入前缀自动联想（如 wind → windows）',
                      value: cfg.enableEnglishCandidates,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableEnglishCandidates: val),
                      ),
                    ),
                    ZhuoSwitchRow(
                      icon: Icons.code_rounded,
                      iconColor: zhuo.inkSecondary,
                      title: '驼峰英文保留',
                      subtitle: '自动保留驼峰拼写的原词候选',
                      value: cfg.autoEnglishCamelcase,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(autoEnglishCamelcase: val),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: ZhuoSpacing.xl),

                // 3. Handwriting Studio Card
                ZhuoSectionHeader(
                  title: '手写输入设置',
                  subtitle: '笔迹实时预览、叠写节奏与手写辅助',
                  icon: Icons.draw_outlined,
                  iconColor: zhuo.brand,
                ),
                const SizedBox(height: ZhuoSpacing.md),
                ZhuoGroupedList(
                  dividerIndent: 16,
                  children: <Widget>[
                    // Live Calligraphy Stroke Preview Strip
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                      child: _CalligraphyPreviewStrip(
                        inkColor: resolvedInkColor,
                        strokeWidth: cfg.handwritingStrokeWidth,
                        inkName: cfg.handwritingInkColor.displayName,
                      ),
                    ),
                    // Stroke Width Slider
                    _SliderSettingRow(
                      icon: Icons.line_weight_rounded,
                      iconColor: zhuo.brand,
                      title: '笔迹粗细',
                      subtitle: '调整手写画板线条宽度',
                      valueLabel: '${cfg.handwritingStrokeWidth.round()} px',
                      minLabel: '3px',
                      maxLabel: '9px',
                      value: cfg.handwritingStrokeWidth,
                      min: 3.0,
                      max: 9.0,
                      divisions: 6,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(handwritingStrokeWidth: val),
                      ),
                    ),
                    // Ink Color Swatch Pills
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              ZhuoIconBadge(
                                icon: Icons.water_drop_outlined,
                                color: resolvedInkColor,
                                size: 32,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '墨水颜色',
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w500,
                                        color: zhuo.inkPrimary,
                                      ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _ResponsiveOptionGrid(
                            wideBreakpoint: 520,
                            items: <Widget>[
                              for (final ink in HandwritingInkColor.values)
                                _InkSwatchPill(
                                  ink: ink,
                                  dotColor: _resolveInkSwatchDot(
                                    ink,
                                    zhuo,
                                    isDark,
                                  ),
                                  selected: cfg.handwritingInkColor == ink,
                                  onTap: () => repository.updateConfig(
                                    cfg.copyWith(handwritingInkColor: ink),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Auto-commit Interval Selector
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              ZhuoIconBadge(
                                icon: Icons.timer_outlined,
                                color: zhuo.accent,
                                size: 32,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      '叠写自动识别上屏间隔',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                            color: zhuo.inkPrimary,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '停笔后自动提交首选字的等待时长',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: zhuo.inkSecondary),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _ResponsiveOptionGrid(
                            wideBreakpoint: 520,
                            items: <Widget>[
                              for (final option in _autoCommitOptions)
                                _OptionPill(
                                  label: option.$2,
                                  selected:
                                      cfg.handwritingAutoCommitMs == option.$1,
                                  onTap: () => repository.updateConfig(
                                    cfg.copyWith(
                                      handwritingAutoCommitMs: option.$1,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Default Keyboard Mode
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              ZhuoIconBadge(
                                icon: Icons.keyboard_outlined,
                                color: zhuo.brand,
                                size: 32,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '默认键盘模式',
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w500,
                                        color: zhuo.inkPrimary,
                                      ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ZhuoSegmentedControl<SoftKeyboardLayout>(
                            selected: cfg.defaultLayout,
                            onChanged: (layout) => repository.updateConfig(
                              cfg.copyWith(defaultLayout: layout),
                            ),
                            items: <ZhuoSegmentItem<SoftKeyboardLayout>>[
                              for (final layout in SoftKeyboardLayout.values)
                                ZhuoSegmentItem<SoftKeyboardLayout>(
                                  value: layout,
                                  label: layout.displayName,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Show Pinyin Annotation Toggle
                    ZhuoSwitchRow(
                      icon: Icons.record_voice_over_outlined,
                      iconColor: zhuo.success,
                      title: '手写候选字显示拼音标注',
                      subtitle: '在手写识别结果旁展示标准拼音',
                      value: cfg.handwritingShowPinyin,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(handwritingShowPinyin: val),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: ZhuoSpacing.xxl),
              ],
            ),
          ),
        );
      },
    );
  }

  static Color _resolveInkSwatchDot(
    HandwritingInkColor ink,
    ZhuoColors zhuo,
    bool isDark,
  ) {
    switch (ink) {
      case HandwritingInkColor.theme:
        return zhuo.brand;
      case HandwritingInkColor.ink:
        return isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
      case HandwritingInkColor.blue:
        return const Color(0xFF0A6CFF);
      case HandwritingInkColor.crimson:
        return const Color(0xFFDC2626);
    }
  }

  static Color _resolveInkPreviewColor(
    HandwritingInkColor ink,
    ZhuoColors zhuo,
    bool isDark,
  ) {
    return _resolveInkSwatchDot(ink, zhuo, isDark);
  }
}

/// Adaptive 2x2 (phones) or 4-column (tablets) gallery of visual keyboard theme cards.
class _ThemeGalleryGrid extends StatelessWidget {
  const _ThemeGalleryGrid({
    required this.selectedPreset,
    required this.onSelect,
  });

  final CandidateThemePreset selectedPreset;
  final ValueChanged<CandidateThemePreset> onSelect;

  @override
  Widget build(BuildContext context) {
    const presets = CandidateThemePreset.values;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 560 ? 4 : 2;
        final rows = <Widget>[];
        for (int i = 0; i < presets.length; i += columns) {
          final rowChildren = <Widget>[];
          for (int c = 0; c < columns; c++) {
            final idx = i + c;
            if (c > 0) {
              rowChildren.add(const SizedBox(width: 10));
            }
            if (idx < presets.length) {
              final preset = presets[idx];
              rowChildren.add(
                Expanded(
                  child: _ThemePreviewCard(
                    preset: preset,
                    selected: selectedPreset == preset,
                    onTap: () => onSelect(preset),
                  ),
                ),
              );
            } else {
              rowChildren.add(const Expanded(child: SizedBox.shrink()));
            }
          }
          if (i > 0) {
            rows.add(const SizedBox(height: 10));
          }
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rowChildren,
            ),
          );
        }
        return Column(mainAxisSize: MainAxisSize.min, children: rows);
      },
    );
  }
}

/// Miniature tactile keyboard theme preview card with live [KeyboardPalette] rendering.
class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final CandidateThemePreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final palette = KeyboardPalette.resolve(preset, brightness);
    final borderRadius = BorderRadius.circular(16);

    return Semantics(
      identifier: 'theme_${preset.wireValue}',
      button: true,
      selected: selected,
      label: preset.displayName,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: zhuo.surface,
          borderRadius: borderRadius,
          border: Border.all(
            color: selected ? zhuo.brand : zhuo.border,
            width: selected ? 2.0 : 1.0,
          ),
          boxShadow: selected
              ? <BoxShadow>[
                  BoxShadow(
                    color: zhuo.brand.withOpacity(isDark ? 0.28 : 0.16),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : isDark
              ? const <BoxShadow>[]
              : <BoxShadow>[
                  BoxShadow(
                    color: zhuo.shadow,
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14.5),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    height: 76,
                    child: CustomPaint(
                      painter: _MiniKeyboardPainter(palette: palette),
                      isComplex: true,
                      willChange: false,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? zhuo.brandSoft.withOpacity(isDark ? 0.55 : 0.75)
                          : zhuo.surface,
                      border: Border(
                        top: BorderSide(color: zhuo.border, width: 0.5),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            preset.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontSize: 13,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: selected
                                      ? zhuo.brand
                                      : zhuo.inkPrimary,
                                ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 18,
                          height: 18,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected ? zhuo.brand : Colors.transparent,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected ? zhuo.brand : zhuo.borderStrong,
                              width: selected ? 0 : 1.25,
                            ),
                          ),
                          child: selected
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 12,
                                  color: isDark
                                      ? const Color(0xFF06131E)
                                      : Colors.white,
                                )
                              : null,
                        ),
                      ],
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

/// Paints an authentic miniature keyboard mockup using [KeyboardPalette] tokens.
class _MiniKeyboardPainter extends CustomPainter {
  const _MiniKeyboardPainter({required this.palette});

  final KeyboardPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    // 1. Keyboard deck background
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = palette.background,
    );

    // 2. Top candidate bar with 3 mini candidate pill slots
    final barH = h * 0.27;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, barH),
      Paint()..color = palette.barBackground,
    );
    canvas.drawLine(
      Offset(0, barH),
      Offset(w, barH),
      Paint()
        ..color = palette.border
        ..strokeWidth = 0.6,
    );

    const padX = 7.0;
    final pillH = math.max(5.5, barH * 0.48);
    final pillY = (barH - pillH) / 2;
    final pill1W = (w - padX * 2) * 0.28;
    final pill2W = (w - padX * 2) * 0.24;
    final pill3W = (w - padX * 2) * 0.20;

    // Active candidate slot (accent tinted)
    final activePill = RRect.fromRectAndRadius(
      Rect.fromLTWH(padX, pillY, pill1W, pillH),
      Radius.circular(pillH / 2),
    );
    canvas.drawRRect(
      activePill,
      Paint()..color = palette.accent.withOpacity(0.18),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          padX + 4,
          pillY + pillH * 0.30,
          math.max(6, pill1W - 8),
          pillH * 0.40,
        ),
        const Radius.circular(2),
      ),
      Paint()..color = palette.accent,
    );

    // Secondary candidate slots
    final slot2X = padX + pill1W + 6;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(slot2X, pillY + pillH * 0.26, pill2W, pillH * 0.48),
        const Radius.circular(3),
      ),
      Paint()..color = palette.textSecondary.withOpacity(0.32),
    );
    final slot3X = slot2X + pill2W + 6;
    if (slot3X + pill3W <= w - padX) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(slot3X, pillY + pillH * 0.26, pill3W, pillH * 0.48),
          const Radius.circular(3),
        ),
        Paint()..color = palette.textSecondary.withOpacity(0.22),
      );
    }

    // 3. Three rows of miniature rounded keycaps
    final deckTop = barH + 5.0;
    final deckH = h - deckTop - 5.0;
    const rowGap = 3.5;
    const keyGap = 2.8;
    final keyH = (deckH - rowGap * 2) / 3.0;
    final deckW = w - padX * 2;
    final keyRadius = Radius.circular(math.min(3.5, keyH * 0.28));

    final keyFill = Paint()..color = palette.keyBackground;
    final actionFill = Paint()..color = palette.actionKeyBackground;
    final accentFill = Paint()..color = palette.accent;
    final shadowPaint = Paint()..color = palette.shadow;
    final borderPaint = Paint()
      ..color = palette.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.45;

    void drawKey(Rect rect, Paint fill, {bool drawBorder = true}) {
      final shadowRect = RRect.fromRectAndRadius(
        rect.shift(const Offset(0, 0.9)),
        keyRadius,
      );
      canvas.drawRRect(shadowRect, shadowPaint);
      final rrect = RRect.fromRectAndRadius(rect, keyRadius);
      canvas.drawRRect(rrect, fill);
      if (drawBorder) {
        canvas.drawRRect(rrect, borderPaint);
      }
    }

    // Row 1: 7 uniform letter keycaps
    const r1Count = 7;
    final r1KeyW = (deckW - keyGap * (r1Count - 1)) / r1Count;
    for (int i = 0; i < r1Count; i++) {
      final x = padX + i * (r1KeyW + keyGap);
      drawKey(Rect.fromLTWH(x, deckTop, r1KeyW, keyH), keyFill);
    }

    // Row 2: 6 staggered letter keycaps
    final r2Top = deckTop + keyH + rowGap;
    const r2Count = 6;
    final r2Inset = r1KeyW * 0.45;
    final r2DeckW = deckW - r2Inset * 2;
    final r2KeyW = (r2DeckW - keyGap * (r2Count - 1)) / r2Count;
    for (int i = 0; i < r2Count; i++) {
      final x = padX + r2Inset + i * (r2KeyW + keyGap);
      drawKey(Rect.fromLTWH(x, r2Top, r2KeyW, keyH), keyFill);
    }

    // Row 3: Action key (left), wide spacebar (center), accent Enter key (right)
    final r3Top = r2Top + keyH + rowGap;
    final leftW = deckW * 0.20;
    final rightW = deckW * 0.23;
    final spaceW = deckW - leftW - rightW - keyGap * 2;

    drawKey(Rect.fromLTWH(padX, r3Top, leftW, keyH), actionFill);

    final spaceRect = Rect.fromLTWH(padX + leftW + keyGap, r3Top, spaceW, keyH);
    drawKey(spaceRect, keyFill);
    // Subtle center bar on spacebar
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: spaceRect.center,
          width: spaceW * 0.34,
          height: 2.0,
        ),
        const Radius.circular(1),
      ),
      Paint()..color = palette.textSecondary.withOpacity(0.32),
    );

    final enterRect = Rect.fromLTWH(
      padX + leftW + keyGap + spaceW + keyGap,
      r3Top,
      rightW,
      keyH,
    );
    drawKey(enterRect, accentFill, drawBorder: false);
    // Crisp return indicator inside accent enter key
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: enterRect.center,
          width: rightW * 0.42,
          height: 2.2,
        ),
        const Radius.circular(1.1),
      ),
      Paint()..color = palette.accentText.withOpacity(0.92),
    );
  }

  @override
  bool shouldRepaint(covariant _MiniKeyboardPainter oldDelegate) {
    return oldDelegate.palette.background != palette.background ||
        oldDelegate.palette.accent != palette.accent ||
        oldDelegate.palette.keyBackground != palette.keyBackground;
  }
}

/// Candidate count row with tabular value pill and compact tactile -/+ stepper buttons.
class _CandidateCountRow extends StatelessWidget {
  const _CandidateCountRow({required this.pageSize, required this.onChanged});

  final int pageSize;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;
    final canDecrement = pageSize > 5;
    final canIncrement = pageSize < 9;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          ZhuoIconBadge(
            icon: Icons.view_column_outlined,
            color: zhuo.brand,
            size: 32,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '每页候选词个数',
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: zhuo.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '每页展示 5–9 个候选项',
                  style: textTheme.bodySmall?.copyWith(
                    color: zhuo.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: zhuo.surfaceRecessed,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: zhuo.border, width: 0.75),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _StepperIconButton(
                  icon: Icons.remove_rounded,
                  tooltip: '减少候选词个数',
                  enabled: canDecrement,
                  onTap: () => onChanged(pageSize - 1),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 42),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '$pageSize 个',
                      textAlign: TextAlign.center,
                      style: ZhuoTheme.tabular(
                        TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: zhuo.brand,
                        ),
                      ),
                    ),
                  ),
                ),
                _StepperIconButton(
                  icon: Icons.add_rounded,
                  tooltip: '增加候选词个数',
                  enabled: canIncrement,
                  onTap: () => onChanged(pageSize + 1),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepperIconButton extends StatelessWidget {
  const _StepperIconButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: enabled ? zhuo.surfaceElevated : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: enabled
                  ? Border.all(color: zhuo.border, width: 0.75)
                  : null,
            ),
            child: Icon(
              icon,
              size: 16,
              color: enabled ? zhuo.inkPrimary : zhuo.inkTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable two-line slider row with icon badge, live tabular value pill, and clean endpoints.
class _SliderSettingRow extends StatelessWidget {
  const _SliderSettingRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.valueLabel,
    required this.minLabel,
    required this.maxLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String valueLabel;
  final String minLabel;
  final String maxLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;
    final sliderTheme = Theme.of(context).sliderTheme.copyWith(
      trackHeight: 4,
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              ZhuoIconBadge(icon: icon, color: iconColor, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: zhuo.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: zhuo.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: zhuo.brandSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: zhuo.brand.withOpacity(0.22),
                    width: 0.75,
                  ),
                ),
                child: Text(
                  valueLabel,
                  style: ZhuoTheme.tabular(
                    TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: zhuo.brand,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Text(
                minLabel,
                style: ZhuoTheme.tabular(
                  TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: zhuo.inkTertiary,
                  ),
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: sliderTheme,
                  child: Slider(
                    value: value.clamp(min, max),
                    min: min,
                    max: max,
                    divisions: divisions,
                    label: valueLabel,
                    onChanged: onChanged,
                  ),
                ),
              ),
              Text(
                maxLabel,
                style: ZhuoTheme.tabular(
                  TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: zhuo.inkTertiary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Live calligraphy stroke preview pad reacting immediately to ink color & stroke width.
class _CalligraphyPreviewStrip extends StatelessWidget {
  const _CalligraphyPreviewStrip({
    required this.inkColor,
    required this.strokeWidth,
    required this.inkName,
  });

  final Color inkColor;
  final double strokeWidth;
  final String inkName;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      height: 112,
      decoration: BoxDecoration(
        color: zhuo.surfaceRecessed.withOpacity(isDark ? 0.85 : 0.60),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: zhuo.border, width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: CustomPaint(
                painter: _CalligraphyPreviewPainter(
                  inkColor: inkColor,
                  strokeWidth: strokeWidth,
                  gridColor: zhuo.borderStrong.withOpacity(isDark ? 0.45 : 0.6),
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              top: 8,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '笔迹实时预览',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: zhuo.inkTertiary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    flex: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: zhuo.surface.withOpacity(isDark ? 0.85 : 0.92),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: zhuo.border, width: 0.75),
                      ),
                      child: Text(
                        '${strokeWidth.round()}px · $inkName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ZhuoTheme.tabular(
                          TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: zhuo.inkSecondary,
                          ),
                        ),
                      ),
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
}

class _CalligraphyPreviewPainter extends CustomPainter {
  const _CalligraphyPreviewPainter({
    required this.inkColor,
    required this.strokeWidth,
    required this.gridColor,
  });

  final Color inkColor;
  final double strokeWidth;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final guidePaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.75;

    // Subtle calligraphy ruled guidelines
    final topRuleY = h * 0.34;
    final midRuleY = h * 0.58;
    final bottomRuleY = h * 0.82;
    canvas.drawLine(
      Offset(12, topRuleY),
      Offset(w - 12, topRuleY),
      guidePaint..color = gridColor.withOpacity(0.35),
    );
    canvas.drawLine(
      Offset(12, bottomRuleY),
      Offset(w - 12, bottomRuleY),
      guidePaint..color = gridColor.withOpacity(0.35),
    );
    _drawDashedLine(
      canvas,
      Offset(12, midRuleY),
      Offset(w - 12, midRuleY),
      guidePaint..color = gridColor.withOpacity(0.55),
    );
    _drawDashedLine(
      canvas,
      Offset(w * 0.5, 24),
      Offset(w * 0.5, h - 8),
      guidePaint..color = gridColor.withOpacity(0.38),
    );

    // Expressive flowing calligraphy curve scaled cleanly to pad width
    final startX = w * 0.14;
    final endX = w * 0.86;
    final span = endX - startX;

    final strokePath = Path()
      ..moveTo(startX, h * 0.68)
      ..cubicTo(
        startX + span * 0.14,
        h * 0.36,
        startX + span * 0.28,
        h * 0.34,
        startX + span * 0.42,
        h * 0.62,
      )
      ..cubicTo(
        startX + span * 0.54,
        h * 0.86,
        startX + span * 0.68,
        h * 0.36,
        startX + span * 0.84,
        h * 0.54,
      )
      ..quadraticBezierTo(startX + span * 0.93, h * 0.64, endX, h * 0.48);

    // Subtle soft ink halo
    final haloPaint = Paint()
      ..color = inkColor.withOpacity(0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth + 4.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0);
    canvas.drawPath(strokePath, haloPaint);

    // Main live ink stroke
    final inkPaint = Paint()
      ..color = inkColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(strokePath, inkPaint);

    // Subtle accent dot flourish to showcase crisp brush tip
    canvas.drawCircle(
      Offset(startX + span * 0.22, h * 0.75),
      math.max(1.8, strokeWidth * 0.34),
      Paint()..color = inkColor.withOpacity(0.88),
    );
  }

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    final total = (end - start).distance;
    if (total <= 0) return;
    final dir = (end - start) / total;
    const dash = 4.5;
    const gap = 4.0;
    double dist = 0;
    while (dist < total) {
      final segEnd = math.min(dist + dash, total);
      canvas.drawLine(start + dir * dist, start + dir * segEnd, paint);
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _CalligraphyPreviewPainter oldDelegate) {
    return oldDelegate.inkColor != inkColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.gridColor != gridColor;
  }
}

/// Clean 2x2 (phones) or 4-column (tablets) equal-width pill grid avoiding orphan wrap rows.
class _ResponsiveOptionGrid extends StatelessWidget {
  const _ResponsiveOptionGrid({required this.items, this.wideBreakpoint = 520});

  final List<Widget> items;
  final double wideBreakpoint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= wideBreakpoint ? 4 : 2;
        final rows = <Widget>[];
        for (int i = 0; i < items.length; i += columns) {
          final rowWidgets = <Widget>[];
          for (int c = 0; c < columns; c++) {
            final idx = i + c;
            if (c > 0) {
              rowWidgets.add(const SizedBox(width: 8));
            }
            if (idx < items.length) {
              rowWidgets.add(Expanded(child: items[idx]));
            } else {
              rowWidgets.add(const Expanded(child: SizedBox.shrink()));
            }
          }
          if (i > 0) {
            rows.add(const SizedBox(height: 8));
          }
          rows.add(Row(children: rowWidgets));
        }
        return Column(mainAxisSize: MainAxisSize.min, children: rows);
      },
    );
  }
}

/// Tactile ink color swatch pill showing a circular color dot and label.
class _InkSwatchPill extends StatelessWidget {
  const _InkSwatchPill({
    required this.ink,
    required this.dotColor,
    required this.selected,
    required this.onTap,
  });

  final HandwritingInkColor ink;
  final Color dotColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderRadius = BorderRadius.circular(12);

    return Semantics(
      button: true,
      selected: selected,
      label: ink.displayName,
      child: Material(
        color: selected
            ? zhuo.brandSoft
            : zhuo.surfaceRecessed.withOpacity(isDark ? 0.72 : 0.62),
        borderRadius: borderRadius,
        child: InkWell(
          onTap: onTap,
          borderRadius: borderRadius,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(
                color: selected ? zhuo.brand : zhuo.border,
                width: selected ? 1.5 : 0.9,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withOpacity(0.32)
                          : Colors.black.withOpacity(0.14),
                      width: 1,
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: dotColor.withOpacity(0.28),
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    ink.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? zhuo.brand : zhuo.inkPrimary,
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

/// Tactile selection pill for discrete timing/interval choices.
class _OptionPill extends StatelessWidget {
  const _OptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderRadius = BorderRadius.circular(12);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected
            ? zhuo.brandSoft
            : zhuo.surfaceRecessed.withOpacity(isDark ? 0.72 : 0.62),
        borderRadius: borderRadius,
        child: InkWell(
          onTap: onTap,
          borderRadius: borderRadius,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(
                color: selected ? zhuo.brand : zhuo.border,
                width: selected ? 1.5 : 0.9,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ZhuoTheme.tabular(
                TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? zhuo.brand : zhuo.inkPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
