import 'package:flutter/material.dart';

import '../../../data/repositories/ime_repository.dart';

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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空用户词库'),
        content: const Text('将清除本地自学习词频、Bigram 上下文及屏蔽词记录，确认继续？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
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
    return ListenableBuilder(
      listenable: widget.repository,
      builder: (context, _) {
        final stats = widget.repository.stats;
        final phrases = widget.repository.customPhrases;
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
                      '本地词库统计（纯本地 mmap + WAL，零云端）',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    _StatRow(label: '系统词库词条数', value: '${stats.systemEntries}'),
                    _StatRow(
                      label: '系统 Bigram 搭配',
                      value: '${stats.systemBigrams}',
                    ),
                    _StatRow(
                      label: '用户自学习词条',
                      value: '${stats.userWords}（累计上屏 ${stats.userCommits} 次）',
                    ),
                    _StatRow(
                      label: '用户上下文 Bigram',
                      value: '${stats.userBigrams}',
                    ),
                    _StatRow(label: '屏蔽词条数', value: '${stats.suppressedWords}'),
                    _StatRow(label: '自定义短语数', value: '${stats.customPhrases}'),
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
                      '词库迁移与备份',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: _importLexicon,
                          icon: const Icon(Icons.file_open_outlined, size: 16),
                          label: const Text('导入 .scel / .yaml / .tsv'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _exportLexicon,
                          icon: const Icon(Icons.ios_share_outlined, size: 16),
                          label: const Text('导出用户词库'),
                        ),
                        TextButton.icon(
                          onPressed: _confirmReset,
                          icon: const Icon(Icons.delete_outline, size: 16),
                          label: const Text('清空自学习记录'),
                        ),
                      ],
                    ),
                    if (_statusMessage.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _statusMessage,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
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
                      '自定义短语',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        SizedBox(
                          width: 96,
                          child: Semantics(
                            textField: true,
                            identifier: 'phrase_code_input',
                            child: TextField(
                              controller: _codeController,
                              decoration: const InputDecoration(
                                labelText: '缩写',
                                hintText: 'yx',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Semantics(
                            textField: true,
                            identifier: 'phrase_text_input',
                            child: TextField(
                              controller: _textController,
                              decoration: const InputDecoration(
                                labelText: '上屏文本',
                                hintText: '常用短语或邮箱',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Semantics(
                          button: true,
                          identifier: 'phrase_add_btn',
                          child: FilledButton(
                            onPressed: _addPhrase,
                            child: const Text('添加'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    for (int i = 0; i < phrases.length; i++)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Chip(
                          label: Text(
                            phrases[i].code,
                            style: const TextStyle(fontFamily: 'monospace'),
                          ),
                        ),
                        title: Text(phrases[i].text),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () =>
                              widget.repository.removeCustomPhraseAt(i),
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

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
