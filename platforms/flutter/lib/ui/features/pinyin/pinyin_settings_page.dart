import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../../domain/models/mobile_config.dart';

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
                      '默认触屏键盘布局',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<SoftKeyboardLayout>(
                      segments: <ButtonSegment<SoftKeyboardLayout>>[
                        for (final layout in SoftKeyboardLayout.values)
                          ButtonSegment<SoftKeyboardLayout>(
                            value: layout,
                            label: Text(layout.displayName),
                          ),
                      ],
                      selected: <SoftKeyboardLayout>{cfg.defaultLayout},
                      onSelectionChanged: (sel) {
                        repository.updateConfig(
                          cfg.copyWith(defaultLayout: sel.first),
                        );
                      },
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
                      '拼音 / 双拼方案',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final schema in PinyinSchemaOption.values)
                      Semantics(
                        identifier: 'schema_${schema.wireValue}',
                        child: RadioListTile<PinyinSchemaOption>(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: schema,
                          groupValue: cfg.pinyinSchema,
                          title: Text(schema.displayName),
                          onChanged: (next) {
                            if (next != null) {
                              repository.updateConfig(
                                cfg.copyWith(pinyinSchema: next),
                              );
                            }
                          },
                        ),
                      ),
                    if (cfg.pinyinSchema.isShuangpin) ...[
                      const Divider(height: 20),
                      Text(
                        '${cfg.pinyinSchema.displayName}键位速查',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      _ShuangpinLegendGrid(
                        hints: cfg.pinyinSchema.shuangpinKeyHints,
                      ),
                    ],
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
                      '模糊音设置 (12 组)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final pair in FuzzyPairOption.all)
                          Semantics(
                            identifier: 'fuzzy_${pair.bit}',
                            child: FilterChip(
                              label: Text(pair.label),
                              selected: (cfg.fuzzyFlags & pair.mask) != 0,
                              onSelected: (enabled) {
                                final nextFlags = enabled
                                    ? (cfg.fuzzyFlags | pair.mask)
                                    : (cfg.fuzzyFlags & ~pair.mask);
                                repository.updateConfig(
                                  cfg.copyWith(fuzzyFlags: nextFlags),
                                );
                              },
                            ),
                          ),
                      ],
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

class _ShuangpinLegendGrid extends StatelessWidget {
  const _ShuangpinLegendGrid({required this.hints});

  final Map<String, String> hints;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entries = hints.entries.toList();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final e in entries)
          Container(
            width: 58,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withOpacity(0.5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  e.key.toUpperCase(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                Text(
                  e.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
