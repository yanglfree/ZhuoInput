import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../core/zhuo_theme.dart';
import '../../core/zhuo_ui_kit.dart';
import '../keyboard/keyboard_view_model.dart';
import '../keyboard/widgets/zhuo_soft_keyboard.dart';

enum _PlaygroundMode { builtIn, systemIme }

/// Playground & System IME Onboarding tab (`演练与启用`).
class SandboxPage extends StatefulWidget {
  const SandboxPage({
    super.key,
    required this.repository,
    required this.keyboardViewModel,
  });

  final ImeRepository repository;
  final KeyboardViewModel keyboardViewModel;

  @override
  State<SandboxPage> createState() => _SandboxPageState();
}

class _SandboxPageState extends State<SandboxPage> {
  final TextEditingController _sandboxController = TextEditingController();
  final TextEditingController _systemTestController = TextEditingController();
  _PlaygroundMode _mode = _PlaygroundMode.builtIn;
  bool _keyboardVisible = true;
  bool _statusExpanded = false;

  @override
  void initState() {
    super.initState();
    widget.keyboardViewModel.attachEditor(
      _sandboxController,
      onHideRequested: () {
        if (mounted) {
          setState(() => _keyboardVisible = false);
        }
      },
    );
  }

  @override
  void dispose() {
    _sandboxController.dispose();
    _systemTestController.dispose();
    super.dispose();
  }

  void _runScenario(String kind) {
    final vm = widget.keyboardViewModel;
    setState(() {
      _mode = _PlaygroundMode.builtIn;
      _keyboardVisible = true;
    });
    vm.resetAll();

    switch (kind) {
      case 'sentence':
        vm.setLayoutMode(SoftKeyboardLayout.qwerty);
        for (final ch in 'nihao'.split('')) {
          vm.onLetterOrDigitTap(ch);
        }
        break;
      case 't9':
        vm.setLayoutMode(SoftKeyboardLayout.t9);
        for (final ch in '64426'.split('')) {
          vm.onLetterOrDigitTap(ch);
        }
        break;
      case 'handwriting':
        vm.setLayoutMode(SoftKeyboardLayout.handwriting);
        break;
      case 'vmode':
        vm.setLayoutMode(SoftKeyboardLayout.qwerty);
        for (final ch in 'v(12+34)*5'.split('')) {
          vm.onLetterOrDigitTap(ch);
        }
        break;
      case 'macro':
        vm.setLayoutMode(SoftKeyboardLayout.qwerty);
        for (final ch in 'rq'.split('')) {
          vm.onLetterOrDigitTap(ch);
        }
        break;
      case 'clear':
        _sandboxController.clear();
        break;
    }
  }

  String _formatCount(int value) {
    final raw = value.toString();
    final buffer = StringBuffer();
    for (int i = 0; i < raw.length; i++) {
      final remaining = raw.length - i;
      if (i > 0 && remaining % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(raw[i]);
    }
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.repository,
        widget.keyboardViewModel,
      ]),
      builder: (context, _) {
        final status = widget.repository.systemStatus;
        final size = MediaQuery.sizeOf(context);
        final isCompactHeight = size.height < 520;
        final horizontalPad = size.width >= 720
            ? 24.0
            : (size.width < 390 ? 12.0 : 16.0);
        final topPad = isCompactHeight ? 6.0 : 10.0;
        final sectionGap = isCompactHeight ? 6.0 : 10.0;

        return Column(
          children: <Widget>[
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: CustomScrollView(
                    slivers: <Widget>[
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPad,
                          topPad,
                          horizontalPad,
                          0,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              _buildStatusCard(
                                context,
                                status,
                                isCompactHeight,
                              ),
                              SizedBox(height: sectionGap),
                              _buildModeToggle(context),
                            ],
                          ),
                        ),
                      ),
                      if (_mode == _PlaygroundMode.builtIn) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(
                              top: sectionGap,
                              bottom: isCompactHeight ? 6.0 : 8.0,
                            ),
                            child: _buildScenarioChips(context, horizontalPad),
                          ),
                        ),
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPad,
                              0,
                              horizontalPad,
                              isCompactHeight ? 6.0 : 10.0,
                            ),
                            child: _buildBuiltInEditorCard(
                              context,
                              isCompactHeight,
                            ),
                          ),
                        ),
                      ] else
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPad,
                            sectionGap,
                            horizontalPad,
                            16.0,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: _buildSystemTestCard(context, status),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_mode == _PlaygroundMode.builtIn && _keyboardVisible)
              ZhuoSoftKeyboard(
                viewModel: widget.keyboardViewModel,
                includeBottomSafeArea: false,
              ),
          ],
        );
      },
    );
  }

  (Color color, String label, IconData icon) _statusVisuals(
    ZhuoColors zhuo,
    ImeSystemStatus status,
  ) {
    if (status.isSelectedAsDefault) {
      return (zhuo.success, '已设为默认', Icons.verified_user_rounded);
    }
    if (status.isEnabledInSystem) {
      return (zhuo.accent, '系统已启用', Icons.verified_user_outlined);
    }
    return (zhuo.warning, '待系统启用', Icons.keyboard_alt_rounded);
  }

  Widget _buildStatusCard(
    BuildContext context,
    ImeSystemStatus status,
    bool isCompactHeight,
  ) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;
    final (badgeColor, badgeText, statusIcon) = _statusVisuals(zhuo, status);
    final formattedEntries = _formatCount(
      widget.repository.stats.systemEntries,
    );

    final compactButtonPadding = const EdgeInsets.symmetric(
      horizontal: 12,
      vertical: 7,
    );

    return ZhuoSurfaceCard(
      padding: EdgeInsets.zero,
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _statusExpanded = !_statusExpanded),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: isCompactHeight ? 7 : 9,
              ),
              child: Row(
                children: <Widget>[
                  ZhuoIconBadge(
                    icon: statusIcon,
                    color: badgeColor,
                    size: isCompactHeight ? 26 : 30,
                    iconSize: isCompactHeight ? 14 : 16,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: widget.repository.isReady
                        ? Text.rich(
                            TextSpan(
                              children: <InlineSpan>[
                                TextSpan(
                                  text: widget.repository.isFullDictLoaded
                                      ? '内核就绪 · '
                                      : '基础词库 · ',
                                  style: textTheme.titleSmall?.copyWith(
                                    color: zhuo.inkPrimary,
                                  ),
                                ),
                                TextSpan(
                                  text: '$formattedEntries 词',
                                  style: ZhuoTheme.tabular(
                                    (textTheme.titleSmall ??
                                            const TextStyle(fontSize: 13.5))
                                        .copyWith(
                                          color: zhuo.inkSecondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : Text(
                            widget.repository.initError ?? '正在加载本地词库...',
                            style: textTheme.titleSmall?.copyWith(
                              color: widget.repository.initError != null
                                  ? zhuo.danger
                                  : zhuo.inkSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    flex: 0,
                    child: ZhuoStatusPill(
                      label: badgeText,
                      color: badgeColor,
                      showDot: true,
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _statusExpanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 18,
                      color: zhuo.inkTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            sizeCurve: Curves.easeOutCubic,
            firstCurve: Curves.easeOut,
            secondCurve: Curves.easeOut,
            crossFadeState: _statusExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Divider(height: 0.5, thickness: 0.5, color: zhuo.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        status.statusSummary,
                        style: textTheme.bodySmall?.copyWith(
                          color: zhuo.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          Semantics(
                            button: true,
                            identifier: 'btn_open_ime_settings',
                            child:
                                (!status.isEnabledInSystem &&
                                    !status.supportsDirectImePicker)
                                ? FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      padding: compactButtonPadding,
                                      minimumSize: const Size(0, 34),
                                    ),
                                    onPressed:
                                        widget.repository.openSystemImeSettings,
                                    icon: const Icon(
                                      Icons.settings_outlined,
                                      size: 15,
                                    ),
                                    label: const Text('前往系统键盘设置'),
                                  )
                                : OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      padding: compactButtonPadding,
                                      minimumSize: const Size(0, 34),
                                    ),
                                    onPressed:
                                        widget.repository.openSystemImeSettings,
                                    icon: const Icon(
                                      Icons.settings_outlined,
                                      size: 15,
                                    ),
                                    label: const Text('前往系统键盘设置'),
                                  ),
                          ),
                          if (status.supportsDirectImePicker)
                            Semantics(
                              button: true,
                              identifier: 'btn_show_ime_picker',
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  padding: compactButtonPadding,
                                  minimumSize: const Size(0, 34),
                                ),
                                onPressed:
                                    widget.repository.showSystemImePicker,
                                icon: const Icon(
                                  Icons.swap_horiz_rounded,
                                  size: 15,
                                ),
                                label: const Text('切换默认输入法'),
                              ),
                            ),
                          Semantics(
                            button: true,
                            identifier: 'btn_refresh_ime_status',
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: compactButtonPadding,
                                minimumSize: const Size(0, 34),
                              ),
                              onPressed: widget.repository.refreshSystemStatus,
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: const Text('刷新状态'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeToggle(BuildContext context) {
    return ZhuoSegmentedControl<_PlaygroundMode>(
      semanticsIdentifier: 'playground_mode_switch',
      selected: _mode,
      onChanged: (next) => setState(() => _mode = next),
      items: const <ZhuoSegmentItem<_PlaygroundMode>>[
        ZhuoSegmentItem<_PlaygroundMode>(
          value: _PlaygroundMode.builtIn,
          icon: Icons.keyboard_rounded,
          label: '内置软键盘演练',
        ),
        ZhuoSegmentItem<_PlaygroundMode>(
          value: _PlaygroundMode.systemIme,
          icon: Icons.edit_note_rounded,
          label: '系统输入法实测',
        ),
      ],
    );
  }

  Widget _buildScenarioChips(BuildContext context, double horizontalPad) {
    final zhuo = context.zhuo;
    final chips =
        <({String id, String label, String kind, IconData icon, Color tint})>[
          (
            id: 'chip_pinyin',
            label: '全拼: 你好',
            kind: 'sentence',
            icon: Icons.keyboard_alt_outlined,
            tint: zhuo.brand,
          ),
          (
            id: 'chip_t9',
            label: '九宫格: 64426',
            kind: 't9',
            icon: Icons.dialpad_rounded,
            tint: zhuo.accent,
          ),
          (
            id: 'chip_handwriting',
            label: '手写演练',
            kind: 'handwriting',
            icon: Icons.draw_rounded,
            tint: zhuo.success,
          ),
          (
            id: 'chip_vmode',
            label: 'v模式算式',
            kind: 'vmode',
            icon: Icons.calculate_outlined,
            tint: zhuo.warning,
          ),
          (
            id: 'chip_macro',
            label: '日期宏 rq',
            kind: 'macro',
            icon: Icons.event_note_rounded,
            tint: zhuo.accent,
          ),
          (
            id: 'chip_clear',
            label: '清空',
            kind: 'clear',
            icon: Icons.cleaning_services_outlined,
            tint: zhuo.inkSecondary,
          ),
        ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < chips.length; i++) ...[
            _ScenarioPill(
              semanticsId: chips[i].id,
              label: chips[i].label,
              icon: chips[i].icon,
              tint: chips[i].tint,
              isSubtle: chips[i].kind == 'clear',
              onTap: () => _runScenario(chips[i].kind),
            ),
            if (i < chips.length - 1) const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _buildBuiltInEditorCard(BuildContext context, bool isCompactHeight) {
    final vm = widget.keyboardViewModel;
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final schemaName = vm.config.pinyinSchema.displayName;
    final layoutName = vm.layoutMode.displayName;
    final preedit = vm.response.preeditText;
    final isComposing = preedit.isNotEmpty;

    return ZhuoSurfaceCard(
      padding: EdgeInsets.all(isCompactHeight ? 10 : 12),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: zhuo.brandSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: zhuo.brand.withOpacity(isDark ? 0.30 : 0.16),
                      width: 0.75,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.tune_rounded, size: 12.5, color: zhuo.brand),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          '$schemaName · $layoutName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.15,
                            fontWeight: FontWeight.w600,
                            color: zhuo.brand,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _sandboxController,
                builder: (context, value, _) {
                  final charCount = value.text.runes.length;
                  return Text(
                    '${_formatCount(charCount)} 字',
                    style: ZhuoTheme.tabular(
                      TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: zhuo.inkTertiary,
                      ),
                    ),
                  );
                },
              ),
              if (!_keyboardVisible) ...[
                const SizedBox(width: 8),
                Semantics(
                  button: true,
                  identifier: 'btn_show_builtin_keyboard',
                  child: Material(
                    color: zhuo.brandSoft,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => setState(() => _keyboardVisible = true),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.keyboard_rounded,
                              size: 14,
                              color: zhuo.brand,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '展开键盘',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: zhuo.brand,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: isCompactHeight ? 8 : 10),
          Expanded(
            child: Semantics(
              textField: true,
              identifier: 'sandbox_editor',
              label: '演练输入区',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!_keyboardVisible) {
                    setState(() => _keyboardVisible = true);
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: double.infinity,
                  constraints: BoxConstraints(
                    minHeight: isCompactHeight ? 62 : 108,
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: isCompactHeight ? 10 : 12,
                  ),
                  decoration: BoxDecoration(
                    color: zhuo.surfaceRecessed.withOpacity(
                      isDark ? 0.56 : 0.52,
                    ),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: isComposing
                          ? zhuo.brand.withOpacity(isDark ? 0.52 : 0.34)
                          : zhuo.border,
                      width: isComposing ? 1.2 : 1,
                    ),
                  ),
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _sandboxController,
                    builder: (context, value, _) {
                      final hasText = value.text.isNotEmpty;
                      return Text.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            if (!hasText && !isComposing)
                              TextSpan(
                                text: '点击下方软键盘试打，支持全拼、双拼、九宫格与手写（纯本地 mmap 解码）…',
                                style: TextStyle(
                                  color: zhuo.inkTertiary,
                                  fontSize: 14.5,
                                  height: 1.55,
                                ),
                              ),
                            if (hasText)
                              TextSpan(
                                text: value.text,
                                style: TextStyle(
                                  color: zhuo.inkPrimary,
                                  fontSize: 17.5,
                                  height: 1.5,
                                  letterSpacing: 0.1,
                                ),
                              ),
                            if (isComposing)
                              TextSpan(
                                text: preedit,
                                style: TextStyle(
                                  color: zhuo.brand,
                                  fontSize: 17.5,
                                  height: 1.5,
                                  fontWeight: FontWeight.w600,
                                  backgroundColor: zhuo.accentSoft.withOpacity(
                                    isDark ? 0.55 : 0.72,
                                  ),
                                  decoration: TextDecoration.underline,
                                  decorationColor: zhuo.accent,
                                  decorationThickness: 2,
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSystemTestCard(BuildContext context, ImeSystemStatus status) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ZhuoSurfaceCard(
      padding: const EdgeInsets.all(16),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ZhuoSectionHeader(
            icon: Icons.keyboard_rounded,
            iconColor: zhuo.brand,
            title: '系统级「卓输入法」全局实测',
            subtitle: status.statusSummary,
          ),
          const SizedBox(height: 14),
          Divider(height: 0.5, thickness: 0.5, color: zhuo.border),
          const SizedBox(height: 14),
          _ActivationStepRow(
            stepNumber: 1,
            completed: status.isEnabledInSystem,
            title: '在系统设置中启用「卓输入法」',
            subtitle: '无需开启完全访问或网络权限，全部词库本地运行',
          ),
          const SizedBox(height: 10),
          _ActivationStepRow(
            stepNumber: 2,
            completed: status.isSelectedAsDefault,
            title: '切换系统键盘至「卓输入法」',
            subtitle: status.supportsDirectImePicker
                ? '点击下方「弹出输入法选择器」直接设为默认输入法'
                : '点按下方输入框呼出键盘，再长按地球键选择「卓输入法」',
          ),
          const SizedBox(height: 10),
          const _ActivationStepRow(
            stepNumber: 3,
            completed: false,
            title: '在下方真实输入框中检验全局体验',
            subtitle: '测试系统级光标跟随、选词与剪贴板联动',
          ),
          const SizedBox(height: 14),
          Semantics(
            textField: true,
            identifier: 'system_ime_textfield',
            child: TextField(
              controller: _systemTestController,
              maxLines: 4,
              minLines: 3,
              style: TextStyle(
                fontSize: 15.5,
                height: 1.45,
                color: zhuo.inkPrimary,
              ),
              decoration: InputDecoration(
                hintText: '点击此处呼出系统键盘，切换至「卓输入法」后即可实测全局打字…',
                filled: true,
                fillColor: zhuo.surfaceRecessed.withOpacity(
                  isDark ? 0.56 : 0.55,
                ),
                contentPadding: const EdgeInsets.all(14),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: <Widget>[
              if (status.supportsDirectImePicker)
                FilledButton.icon(
                  onPressed: widget.repository.showSystemImePicker,
                  icon: const Icon(Icons.keyboard_rounded, size: 16),
                  label: const Text('弹出输入法选择器'),
                ),
              if (status.supportsDirectImePicker)
                OutlinedButton.icon(
                  onPressed: widget.repository.openSystemImeSettings,
                  icon: const Icon(Icons.settings_outlined, size: 16),
                  label: const Text('打开系统设置'),
                )
              else
                FilledButton.icon(
                  onPressed: widget.repository.openSystemImeSettings,
                  icon: const Icon(Icons.settings_outlined, size: 16),
                  label: const Text('打开系统设置'),
                ),
              TextButton.icon(
                onPressed: widget.repository.refreshSystemStatus,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('刷新状态'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScenarioPill extends StatelessWidget {
  const _ScenarioPill({
    required this.semanticsId,
    required this.label,
    required this.icon,
    required this.tint,
    required this.onTap,
    this.isSubtle = false,
  });

  final String semanticsId;
  final String label;
  final IconData icon;
  final Color tint;
  final VoidCallback onTap;
  final bool isSubtle;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isSubtle
        ? zhuo.surfaceRecessed.withOpacity(isDark ? 0.72 : 0.85)
        : zhuo.surface;

    return Semantics(
      button: true,
      identifier: semanticsId,
      label: label,
      child: Material(
        color: bg,
        shape: StadiumBorder(
          side: BorderSide(
            color: isSubtle
                ? zhuo.border
                : zhuo.borderStrong.withOpacity(isDark ? 0.72 : 0.65),
            width: 0.9,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          splashColor: tint.withOpacity(0.12),
          highlightColor: tint.withOpacity(0.06),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 13.5, color: tint),
                const SizedBox(width: 5),
                Text(
                  label,
                  maxLines: 1,
                  style: ZhuoTheme.tabular(
                    TextStyle(
                      fontSize: 12,
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      color: isSubtle ? zhuo.inkSecondary : zhuo.inkPrimary,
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

class _ActivationStepRow extends StatelessWidget {
  const _ActivationStepRow({
    required this.stepNumber,
    required this.completed,
    required this.title,
    required this.subtitle,
  });

  final int stepNumber;
  final bool completed;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final badgeColor = completed ? zhuo.success : zhuo.brand;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 22,
          height: 22,
          margin: const EdgeInsets.only(top: 1),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: completed
                ? badgeColor
                : badgeColor.withOpacity(isDark ? 0.20 : 0.10),
            shape: BoxShape.circle,
            border: completed
                ? null
                : Border.all(
                    color: badgeColor.withOpacity(isDark ? 0.42 : 0.28),
                    width: 1,
                  ),
          ),
          child: completed
              ? Icon(
                  Icons.check_rounded,
                  size: 13.5,
                  color: isDark ? const Color(0xFF06131E) : Colors.white,
                )
              : Text(
                  '$stepNumber',
                  style: ZhuoTheme.tabular(
                    TextStyle(
                      fontSize: 11.5,
                      height: 1.0,
                      fontWeight: FontWeight.w700,
                      color: badgeColor,
                    ),
                  ),
                ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: zhuo.inkPrimary,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: textTheme.bodySmall?.copyWith(color: zhuo.inkSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
