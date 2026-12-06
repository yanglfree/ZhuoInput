import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../../domain/models/mobile_config.dart';

/// Smart input features, candidate pagination, keyboard height, and theme presets.
class SmartAppearancePage extends StatelessWidget {
  const SmartAppearancePage({super.key, required this.repository});

  final ImeRepository repository;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) {
        final cfg = repository.config;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '键盘主题',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in CandidateThemePreset.values)
                          Semantics(
                            identifier: 'theme_${preset.wireValue}',
                            child: ChoiceChip(
                              label: Text(preset.displayName),
                              selected: cfg.candidateTheme == preset,
                              onSelected: (_) {
                                repository.updateConfig(
                                  cfg.copyWith(candidateTheme: preset),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(child: Text('每页候选词个数：${cfg.pageSize}')),
                        IconButton(
                          onPressed: cfg.pageSize > 5
                              ? () => repository.updateConfig(
                                  cfg.copyWith(pageSize: cfg.pageSize - 1),
                                )
                              : null,
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        IconButton(
                          onPressed: cfg.pageSize < 9
                              ? () => repository.updateConfig(
                                  cfg.copyWith(pageSize: cfg.pageSize + 1),
                                )
                              : null,
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('键盘高度缩放'),
                        Expanded(
                          child: Slider(
                            value: cfg.keyboardHeightScale,
                            min: 0.85,
                            max: 1.25,
                            divisions: 8,
                            label:
                                '${(cfg.keyboardHeightScale * 100).round()}%',
                            onChanged: (val) {
                              repository.updateConfig(
                                cfg.copyWith(keyboardHeightScale: val),
                              );
                            },
                          ),
                        ),
                        Text('${(cfg.keyboardHeightScale * 100).round()}%'),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('按键触觉反馈（Haptics）'),
                      value: cfg.enableHaptics,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableHaptics: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('按键放大气泡预览'),
                      value: cfg.enableKeyPopup,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableKeyPopup: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('切换中英/简繁显示提示徽标'),
                      value: cfg.showHudBadge,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(showHudBadge: val),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '智能输入引擎特性',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('繁体中文输出（OpenCC 词组级消歧）'),
                      value: cfg.isTraditional,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(
                          charset: val ? 'traditional' : 'simplified',
                        ),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('智能数字标点（3.14 / 14:30 保持半角）'),
                      value: cfg.smartNumericPunct,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(smartNumericPunct: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('简拼 / 超级简拼（nh / zhsrmghg）'),
                      value: cfg.enableAbbrevPinyin,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableAbbrevPinyin: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('智能拼写纠错（ygno -> 用）'),
                      value: cfg.enableTypoCorrection,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableTypoCorrection: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('v 模式（算式计算、大写金额、英文直通）'),
                      value: cfg.enableVMode,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableVMode: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('动态日期时间宏（rq / sj / xq）'),
                      value: cfg.enableMacros,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableMacros: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('英文候选与前缀联想（wind -> windows）'),
                      value: cfg.enableEnglishCandidates,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(enableEnglishCandidates: val),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('驼峰英文自动保留原词候选'),
                      value: cfg.autoEnglishCamelcase,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(autoEnglishCamelcase: val),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '手写输入设置',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    const Text('默认键盘模式'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final layout in SoftKeyboardLayout.values)
                          ChoiceChip(
                            label: Text(layout.displayName),
                            selected: cfg.defaultLayout == layout,
                            onSelected: (_) => repository.updateConfig(
                              cfg.copyWith(defaultLayout: layout),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text('笔迹粗细'),
                        Expanded(
                          child: Slider(
                            value: cfg.handwritingStrokeWidth,
                            min: 3.0,
                            max: 9.0,
                            divisions: 6,
                            label: '${cfg.handwritingStrokeWidth.round()}px',
                            onChanged: (val) => repository.updateConfig(
                              cfg.copyWith(handwritingStrokeWidth: val),
                            ),
                          ),
                        ),
                        Text('${cfg.handwritingStrokeWidth.round()}px'),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text('叠写自动识别上屏间隔'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final item in const <(int, String)>[
                          (650, '快 (0.65s)'),
                          (950, '适中 (0.95s)'),
                          (1350, '慢 (1.35s)'),
                          (0, '关闭叠写'),
                        ])
                          ChoiceChip(
                            label: Text(item.$2),
                            selected: cfg.handwritingAutoCommitMs == item.$1,
                            onSelected: (_) => repository.updateConfig(
                              cfg.copyWith(handwritingAutoCommitMs: item.$1),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text('墨水颜色'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final ink in HandwritingInkColor.values)
                          ChoiceChip(
                            label: Text(ink.displayName),
                            selected: cfg.handwritingInkColor == ink,
                            onSelected: (_) => repository.updateConfig(
                              cfg.copyWith(handwritingInkColor: ink),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('手写候选字显示拼音标注'),
                      value: cfg.handwritingShowPinyin,
                      onChanged: (val) => repository.updateConfig(
                        cfg.copyWith(handwritingShowPinyin: val),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
