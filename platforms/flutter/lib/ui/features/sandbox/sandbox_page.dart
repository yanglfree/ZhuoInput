import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../core/zhuo_theme.dart';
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.repository,
        widget.keyboardViewModel,
      ]),
      builder: (context, _) {
        final status = widget.repository.systemStatus;
        final isCompactHeight = MediaQuery.sizeOf(context).height < 520;
        final palette = KeyboardPalette.resolve(
          widget.keyboardViewModel.config.candidateTheme,
          Theme.of(context).brightness,
        );

        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  14,
                  isCompactHeight ? 6 : 10,
                  14,
                  8,
                ),
                children: [
                  _buildStatusCard(context, status, isCompactHeight),
                  SizedBox(height: isCompactHeight ? 6 : 10),
                  _buildModeToggle(context),
                  SizedBox(height: isCompactHeight ? 6 : 10),
                  if (_mode == _PlaygroundMode.builtIn) ...[
                    _buildScenarioChips(context),
                    SizedBox(height: isCompactHeight ? 6 : 8),
                    _buildBuiltInEditorCard(context, palette, isCompactHeight),
                  ] else
                    _buildSystemTestCard(context, status),
                ],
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

  Widget _buildStatusCard(
    BuildContext context,
    ImeSystemStatus status,
    bool isCompactHeight,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final badgeColor = status.isSelectedAsDefault
        ? Colors.green
        : (status.isEnabledInSystem ? Colors.blue : Colors.orange);
    final badgeText = status.isSelectedAsDefault
        ? '已设为默认'
        : (status.isEnabledInSystem ? '系统已启用' : '待系统启用');

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: isCompactHeight ? 8 : 10,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => setState(() => _statusExpanded = !_statusExpanded),
              child: Row(
                children: [
                  Icon(
                    status.isEnabledInSystem
                        ? Icons.verified_user_outlined
                        : Icons.keyboard_alt_outlined,
                    size: 18,
                    color: badgeColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.repository.isReady
                          ? (widget.repository.isFullDictLoaded
                                ? '内核就绪 (${widget.repository.stats.systemEntries} 词)'
                                : '基础词库就绪 (${widget.repository.stats.systemEntries} 词)')
                          : (widget.repository.initError ?? '正在加载本地词库...'),
                      style: Theme.of(context).textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _statusExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            if (_statusExpanded) ...[
              const SizedBox(height: 8),
              Text(
                status.statusSummary,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Semantics(
                    button: true,
                    identifier: 'btn_open_ime_settings',
                    child: OutlinedButton.icon(
                      onPressed: widget.repository.openSystemImeSettings,
                      icon: const Icon(Icons.settings_outlined, size: 16),
                      label: const Text('前往系统键盘设置'),
                    ),
                  ),
                  if (status.supportsDirectImePicker)
                    Semantics(
                      button: true,
                      identifier: 'btn_show_ime_picker',
                      child: FilledButton.tonalIcon(
                        onPressed: widget.repository.showSystemImePicker,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                        label: const Text('切换默认输入法'),
                      ),
                    ),
                  Semantics(
                    button: true,
                    identifier: 'btn_refresh_ime_status',
                    child: TextButton.icon(
                      onPressed: widget.repository.refreshSystemStatus,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('刷新状态'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildModeToggle(BuildContext context) {
    return Semantics(
      identifier: 'playground_mode_switch',
      child: SegmentedButton<_PlaygroundMode>(
        segments: const <ButtonSegment<_PlaygroundMode>>[
          ButtonSegment<_PlaygroundMode>(
            value: _PlaygroundMode.builtIn,
            icon: Icon(Icons.keyboard_outlined, size: 16),
            label: Text('内置软键盘演练'),
          ),
          ButtonSegment<_PlaygroundMode>(
            value: _PlaygroundMode.systemIme,
            icon: Icon(Icons.edit_note_rounded, size: 16),
            label: Text('系统输入法实测'),
          ),
        ],
        selected: <_PlaygroundMode>{_mode},
        onSelectionChanged: (sel) {
          setState(() => _mode = sel.first);
        },
      ),
    );
  }

  Widget _buildScenarioChips(BuildContext context) {
    final chips = <(String, String, String)>[
      ('chip_pinyin', '全拼: 你好', 'sentence'),
      ('chip_t9', '九宫格: 64426', 't9'),
      ('chip_handwriting', '手写演练', 'handwriting'),
      ('chip_vmode', 'v模式算式', 'vmode'),
      ('chip_macro', '日期宏 rq', 'macro'),
      ('chip_clear', '清空', 'clear'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final item in chips) ...[
            Semantics(
              button: true,
              identifier: item.$1,
              label: item.$2,
              child: ActionChip(
                label: Text(item.$2, style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                onPressed: () => _runScenario(item.$3),
              ),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _buildBuiltInEditorCard(
    BuildContext context,
    KeyboardPalette palette,
    bool isCompactHeight,
  ) {
    final vm = widget.keyboardViewModel;
    final scheme = Theme.of(context).colorScheme;
    final schemaName = vm.config.pinyinSchema.displayName;
    final layoutName = vm.layoutMode.displayName;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '$schemaName · $layoutName',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if (!_keyboardVisible)
                  Semantics(
                    button: true,
                    identifier: 'btn_show_builtin_keyboard',
                    child: TextButton.icon(
                      onPressed: () => setState(() => _keyboardVisible = true),
                      icon: const Icon(Icons.keyboard_rounded, size: 16),
                      label: const Text('展开键盘'),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Semantics(
              textField: true,
              identifier: 'sandbox_editor',
              label: '演练输入区',
              child: GestureDetector(
                onTap: () {
                  if (!_keyboardVisible) {
                    setState(() => _keyboardVisible = true);
                  }
                },
                child: Container(
                  width: double.infinity,
                  constraints: BoxConstraints(
                    minHeight: isCompactHeight ? 58 : 96,
                  ),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.border),
                  ),
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _sandboxController,
                    builder: (context, value, _) {
                      final hasText = value.text.isNotEmpty;
                      final preedit = vm.response.preeditText;
                      return Text.rich(
                        TextSpan(
                          children: [
                            if (!hasText && preedit.isEmpty)
                              TextSpan(
                                text: '点击下方软键盘试打（零网络权限、纯本地 mmap 解码）…',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant.withOpacity(
                                    0.7,
                                  ),
                                  fontSize: 15,
                                ),
                              ),
                            if (hasText)
                              TextSpan(
                                text: value.text,
                                style: TextStyle(
                                  color: scheme.onSurface,
                                  fontSize: 17,
                                  height: 1.4,
                                ),
                              ),
                            if (preedit.isNotEmpty)
                              TextSpan(
                                text: preedit,
                                style: TextStyle(
                                  color: palette.accent,
                                  fontSize: 17,
                                  decoration: TextDecoration.underline,
                                  fontWeight: FontWeight.w600,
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
          ],
        ),
      ),
    );
  }

  Widget _buildSystemTestCard(BuildContext context, ImeSystemStatus status) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '系统级「卓输入法」全局实测',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              status.statusSummary,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Semantics(
              textField: true,
              identifier: 'system_ime_textfield',
              child: TextField(
                controller: _systemTestController,
                maxLines: 4,
                minLines: 3,
                decoration: const InputDecoration(
                  hintText: '点击此处呼出系统键盘，切换至「卓输入法」后即可实测全局打字…',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: widget.repository.openSystemImeSettings,
                  icon: const Icon(Icons.settings_outlined, size: 16),
                  label: const Text('打开系统设置'),
                ),
                if (status.supportsDirectImePicker)
                  FilledButton.icon(
                    onPressed: widget.repository.showSystemImePicker,
                    icon: const Icon(Icons.keyboard_rounded, size: 16),
                    label: const Text('弹出输入法选择器'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
