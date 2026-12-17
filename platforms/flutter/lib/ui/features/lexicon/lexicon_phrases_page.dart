import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../core/zhuo_theme.dart';
import '../../core/zhuo_ui_kit.dart';

/// Local dictionary stats, `.scel`/`.yaml`/`.tsv` import/export, and custom phrases CRUD.
class LexiconPhrasesPage extends StatefulWidget {
  const LexiconPhrasesPage({super.key, required this.repository});

  final ImeRepository repository;

  @override
  State<LexiconPhrasesPage> createState() => _LexiconPhrasesPageState();
}

class _LexiconPhrasesPageState extends State<LexiconPhrasesPage> {
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _textController = TextEditingController();
  String _statusMessage = '';

  @override
  void dispose() {
    _codeController.dispose();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _importLexicon() async {
    final msg = await widget.repository.pickAndImportLexicon();
    if (mounted) {
      setState(() => _statusMessage = msg);
    }
  }

  Future<void> _exportLexicon() async {
    final ok = await widget.repository.exportUserLexicon();
    if (mounted) {
      setState(() {
        _statusMessage = ok ? '已导出用户词库 (.tsv)' : '导出取消或当前无可用存储权限';
      });
    }
  }

  Future<void> _confirmReset() async {
    final zhuo = context.zhuo;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: <Widget>[
            ZhuoIconBadge(
              icon: Icons.warning_amber_rounded,
              color: zhuo.danger,
              size: 32,
              iconSize: 18,
            ),
            const SizedBox(width: 10),
            const Expanded(child: Text('清空用户词库')),
          ],
        ),
        content: const Text('将清除本地自学习词频、Bigram 上下文及屏蔽词记录，确认继续？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: zhuo.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final resetOk = await widget.repository.resetUserLexicon();
      if (mounted) {
        setState(() {
          _statusMessage = resetOk ? '已清空用户自学习词库' : '清空失败';
        });
      }
    }
  }

  Future<void> _addPhrase() async {
    final code = _codeController.text.trim().toLowerCase();
    final text = _textController.text.trim();
    if (code.isEmpty || text.isEmpty) return;
    await widget.repository.addCustomPhrase(code, text);
    _codeController.clear();
    _textController.clear();
    if (mounted) {
      setState(() => _statusMessage = '已添加短语「$code → $text」');
    }
  }

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;

    return ListenableBuilder(
      listenable: widget.repository,
      builder: (context, _) {
        final stats = widget.repository.stats;
        final phrases = widget.repository.customPhrases;

        return SingleChildScrollView(
          child: ZhuoPageContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _LocalEngineHeroCard(stats: stats),
                const SizedBox(height: 10),
                _BentoStatsGrid(stats: stats),
                const ZhuoSectionGap(compact: true),
                ZhuoSectionHeader(
                  title: '词库迁移与备份',
                  subtitle: '兼容搜狗细胞词库与标准文本格式',
                  icon: Icons.sync_alt_rounded,
                  iconColor: zhuo.brand,
                ),
                const SizedBox(height: 8),
                ZhuoGroupedList(
                  dividerIndent: 58,
                  children: <Widget>[
                    _LexiconActionTile(
                      icon: Icons.file_open_outlined,
                      color: zhuo.brand,
                      title: '导入词库',
                      subtitle: '导入 .scel / .yaml / .tsv',
                      onTap: _importLexicon,
                    ),
                    _LexiconActionTile(
                      icon: Icons.ios_share_rounded,
                      color: zhuo.accent,
                      title: '导出用户词库',
                      subtitle: '导出为 .tsv 备份文件',
                      onTap: _exportLexicon,
                    ),
                    _LexiconActionTile(
                      icon: Icons.delete_outline_rounded,
                      color: zhuo.danger,
                      title: '清空自学习记录',
                      subtitle: '清除词频、上下文与屏蔽词',
                      destructive: true,
                      onTap: _confirmReset,
                    ),
                  ],
                ),
                if (_statusMessage.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _StatusFeedbackBanner(
                    message: _statusMessage,
                    onDismiss: () => setState(() => _statusMessage = ''),
                  ),
                ],
                const ZhuoSectionGap(compact: true),
                ZhuoSectionHeader(
                  title: '自定义短语',
                  subtitle: '输入缩写即可一键展开常用文本',
                  icon: Icons.bolt_rounded,
                  iconColor: zhuo.accent,
                ),
                const SizedBox(height: 8),
                _CustomPhrasesCard(
                  codeController: _codeController,
                  textController: _textController,
                  phrases: phrases,
                  onAdd: _addPhrase,
                  onRemoveAt: widget.repository.removeCustomPhraseAt,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LocalEngineHeroCard extends StatelessWidget {
  const _LocalEngineHeroCard({required this.stats});

  final DictionaryStats stats;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ZhuoSurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[zhuo.heroStart, zhuo.heroEnd],
      ),
      border: Border.all(
        color: const Color(0xFF38BDF8).withOpacity(isDark ? 0.30 : 0.22),
        width: 1,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          const ZhuoBrandMark(size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: <Widget>[
                      const Text(
                        '本地词库引擎',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.25,
                          height: 1.2,
                          color: Colors.white,
                        ),
                      ),
                      _HeroEntryBadge(
                        label: '${_formatInt(stats.systemEntries)} 词条',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '纯本地 mmap + WAL · 零云端上传',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    height: 1.3,
                    color: Colors.white.withOpacity(0.76),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroEntryBadge extends StatelessWidget {
  const _HeroEntryBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    const cyan = Color(0xFF38BDF8);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: cyan.withOpacity(0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cyan.withOpacity(0.42), width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: cyan,
              shape: BoxShape.circle,
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: cyan.withOpacity(0.65),
                  blurRadius: 5,
                  spreadRadius: 0.5,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: ZhuoTheme.tabular(
              const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                height: 1.15,
                letterSpacing: -0.1,
                color: Color(0xFFBAE6FD),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BentoStatsGrid extends StatelessWidget {
  const _BentoStatsGrid({required this.stats});

  final DictionaryStats stats;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final items = <_MetricSpec>[
      _MetricSpec(
        label: '系统词库词条数',
        value: _formatInt(stats.systemEntries),
        icon: Icons.menu_book_rounded,
        color: zhuo.brand,
      ),
      _MetricSpec(
        label: '系统 Bigram 搭配',
        value: _formatInt(stats.systemBigrams),
        icon: Icons.hub_outlined,
        color: zhuo.accent,
      ),
      _MetricSpec(
        label: '用户自学习词条',
        value: _formatInt(stats.userWords),
        caption: '累计上屏 ${_formatInt(stats.userCommits)} 次',
        icon: Icons.auto_awesome_rounded,
        color: zhuo.success,
      ),
      _MetricSpec(
        label: '用户上下文 Bigram',
        value: _formatInt(stats.userBigrams),
        icon: Icons.timeline_rounded,
        color: zhuo.brand,
      ),
      _MetricSpec(
        label: '屏蔽词条数',
        value: _formatInt(stats.suppressedWords),
        icon: Icons.block_rounded,
        color: zhuo.warning,
      ),
      _MetricSpec(
        label: '自定义短语数',
        value: _formatInt(stats.customPhrases),
        icon: Icons.bolt_rounded,
        color: zhuo.accent,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 600 ? 3 : 2;
        final rows = <Widget>[];
        for (int start = 0; start < items.length; start += columns) {
          final rowChildren = <Widget>[];
          for (int offset = 0; offset < columns; offset++) {
            final idx = start + offset;
            if (offset > 0) {
              rowChildren.add(const SizedBox(width: 8));
            }
            if (idx < items.length) {
              rowChildren.add(
                Expanded(child: _MetricBentoTile(spec: items[idx])),
              );
            } else {
              rowChildren.add(const Expanded(child: SizedBox.shrink()));
            }
          }
          if (start > 0) {
            rows.add(const SizedBox(height: 8));
          }
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rowChildren,
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}

class _MetricSpec {
  const _MetricSpec({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.caption,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final String? caption;
}

class _MetricBentoTile extends StatelessWidget {
  const _MetricBentoTile({required this.spec});

  final _MetricSpec spec;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;

    return ZhuoSurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      radius: 15,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              ZhuoIconBadge(
                icon: spec.icon,
                color: spec.color,
                size: 24,
                iconSize: 13.5,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  spec.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: zhuo.inkSecondary,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  spec.value,
                  style: ZhuoTheme.tabular(
                    TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                      height: 1.15,
                      color: zhuo.inkPrimary,
                    ),
                  ),
                ),
              ),
              if (spec.caption != null) ...[
                const SizedBox(height: 2),
                Text(
                  spec.caption!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ZhuoTheme.tabular(
                    textTheme.labelSmall?.copyWith(
                          color: zhuo.inkTertiary,
                          height: 1.25,
                        ) ??
                        TextStyle(fontSize: 11, color: zhuo.inkTertiary),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _LexiconActionTile extends StatelessWidget {
  const _LexiconActionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: <Widget>[
            ZhuoIconBadge(icon: icon, color: color, size: 32, iconSize: 17),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: destructive ? zhuo.danger : zhuo.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: zhuo.inkSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 19,
              color: destructive
                  ? zhuo.danger.withOpacity(0.65)
                  : zhuo.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusFeedbackBanner extends StatelessWidget {
  const _StatusFeedbackBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isWarning = message.contains('失败') || message.contains('取消');
    final tone = isWarning ? zhuo.warning : zhuo.success;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
      decoration: BoxDecoration(
        color: tone.withOpacity(isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: tone.withOpacity(isDark ? 0.34 : 0.24),
          width: 0.75,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Icon(
            isWarning
                ? Icons.info_outline_rounded
                : Icons.check_circle_outline_rounded,
            size: 17,
            color: tone,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: isDark ? zhuo.inkPrimary : tone,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: onDismiss,
            tooltip: '关闭提示',
            icon: Icon(Icons.close_rounded, size: 16, color: tone),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}

class _CustomPhrasesCard extends StatelessWidget {
  const _CustomPhrasesCard({
    required this.codeController,
    required this.textController,
    required this.phrases,
    required this.onAdd,
    required this.onRemoveAt,
  });

  final TextEditingController codeController;
  final TextEditingController textController;
  final List<CustomPhraseEntry> phrases;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemoveAt;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;

    // Preserve exact TextField ordering (0 = phrase_code_input, 1 = phrase_text_input).
    final codeField = Semantics(
      textField: true,
      identifier: 'phrase_code_input',
      child: TextField(
        controller: codeController,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          labelText: '缩写',
          hintText: 'yx',
          contentPadding: EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        ),
      ),
    );

    final textField = Semantics(
      textField: true,
      identifier: 'phrase_text_input',
      child: TextField(
        controller: textController,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => onAdd(),
        decoration: const InputDecoration(
          labelText: '上屏文本',
          hintText: '常用短语或邮箱',
          contentPadding: EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        ),
      ),
    );

    final addButton = Semantics(
      button: true,
      identifier: 'phrase_add_btn',
      child: FilledButton(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          minimumSize: const Size(0, 40),
        ),
        onPressed: onAdd,
        child: const Text('添加'),
      ),
    );

    return ZhuoSurfaceCard(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              final useInlineRow =
                  constraints.maxWidth >= 285 * textScale.clamp(1.0, 1.35);
              if (useInlineRow) {
                final codeWidth = constraints.maxWidth >= 460 ? 112.0 : 84.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    SizedBox(width: codeWidth, child: codeField),
                    const SizedBox(width: 8),
                    Expanded(child: textField),
                    const SizedBox(width: 8),
                    addButton,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      SizedBox(width: 96, child: codeField),
                      const SizedBox(width: 8),
                      Expanded(child: textField),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerRight, child: addButton),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          if (phrases.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: BoxDecoration(
                color: zhuo.surfaceRecessed.withOpacity(isDark ? 0.55 : 0.65),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: zhuo.border, width: 0.75),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.short_text_rounded,
                    size: 22,
                    color: zhuo.inkTertiary,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '暂无自定义短语，输入缩写即可一键展开邮箱、地址或常用回复',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: zhuo.inkSecondary,
                    ),
                  ),
                ],
              ),
            )
          else ...[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '已配置 ${phrases.length} 条',
                    style: ZhuoTheme.tabular(
                      textTheme.labelMedium?.copyWith(
                            color: zhuo.inkTertiary,
                            fontWeight: FontWeight.w600,
                          ) ??
                          TextStyle(fontSize: 12, color: zhuo.inkTertiary),
                    ),
                  ),
                ),
                Text(
                  '缩写 → 展开',
                  style: textTheme.labelSmall?.copyWith(
                    color: zhuo.inkTertiary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Divider(height: 0.5, thickness: 0.5, color: zhuo.border),
            for (int i = 0; i < phrases.length; i++) ...[
              _CustomPhraseRow(
                entry: phrases[i],
                onDelete: () => onRemoveAt(i),
              ),
              if (i < phrases.length - 1)
                Divider(height: 0.5, thickness: 0.5, color: zhuo.border),
            ],
          ],
        ],
      ),
    );
  }
}

class _CustomPhraseRow extends StatelessWidget {
  const _CustomPhraseRow({required this.entry, required this.onDelete});

  final CustomPhraseEntry entry;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 50, maxWidth: 68),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: zhuo.brandSoft,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: zhuo.brand.withOpacity(isDark ? 0.36 : 0.22),
                  width: 0.75,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  entry.code,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: zhuo.brand,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '→',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: zhuo.inkTertiary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              entry.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyMedium?.copyWith(color: zhuo.inkPrimary),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: zhuo.inkTertiary,
            ),
            tooltip: '删除短语',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: EdgeInsets.zero,
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

String _formatInt(int value) {
  final negative = value < 0;
  final digits = value.abs().toString();
  final buf = StringBuffer();
  for (int i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buf.write(',');
    }
    buf.write(digits[i]);
  }
  return negative ? '-$buf' : buf.toString();
}
