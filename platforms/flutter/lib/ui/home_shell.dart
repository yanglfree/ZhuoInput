import 'package:flutter/material.dart';

import '../data/repositories/ime_repository.dart';
import 'features/keyboard/keyboard_view_model.dart';
import 'features/lexicon/lexicon_phrases_page.dart';
import 'features/pinyin/pinyin_settings_page.dart';
import 'features/sandbox/sandbox_page.dart';
import 'features/smart/smart_appearance_page.dart';

/// Adaptive 4-tab shell switching between bottom [NavigationBar] (phones) and [NavigationRail] (tablets).
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.repository,
    required this.keyboardViewModel,
  });

  final ImeRepository repository;
  final KeyboardViewModel keyboardViewModel;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;

  static const List<(String id, String label, IconData icon)> _tabs =
      <(String, String, IconData)>[
        ('tab_sandbox', '演练', Icons.keyboard_outlined),
        ('tab_pinyin', '拼音', Icons.translate_rounded),
        ('tab_smart', '智能与外观', Icons.tune_rounded),
        ('tab_lexicon', '词库', Icons.library_books_outlined),
      ];

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final useRail = width >= 720.0;
    final isCompactHeight = MediaQuery.sizeOf(context).height < 520;

    final body = IndexedStack(
      index: _selectedIndex,
      children: <Widget>[
        ExcludeSemantics(
          excluding: _selectedIndex != 0,
          child: SandboxPage(
            repository: widget.repository,
            keyboardViewModel: widget.keyboardViewModel,
          ),
        ),
        ExcludeSemantics(
          excluding: _selectedIndex != 1,
          child: PinyinSettingsPage(repository: widget.repository),
        ),
        ExcludeSemantics(
          excluding: _selectedIndex != 2,
          child: SmartAppearancePage(repository: widget.repository),
        ),
        ExcludeSemantics(
          excluding: _selectedIndex != 3,
          child: LexiconPhrasesPage(repository: widget.repository),
        ),
      ],
    );

    return Scaffold(
      appBar: isCompactHeight
          ? null
          : AppBar(title: const Text('卓输入法 · ZhuoInput'), centerTitle: false),
      body: SafeArea(
        top: isCompactHeight,
        bottom: false,
        child: useRail
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: _selectedIndex,
                    labelType: NavigationRailLabelType.all,
                    onDestinationSelected: (idx) =>
                        setState(() => _selectedIndex = idx),
                    destinations: [
                      for (final tab in _tabs)
                        NavigationRailDestination(
                          icon: Semantics(
                            identifier: tab.$1,
                            child: Icon(tab.$3),
                          ),
                          label: Text(tab.$2),
                        ),
                    ],
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: body),
                ],
              )
            : body,
      ),
      bottomNavigationBar: useRail
          ? null
          : NavigationBar(
              height: isCompactHeight ? 54 : 68,
              selectedIndex: _selectedIndex,
              onDestinationSelected: (idx) =>
                  setState(() => _selectedIndex = idx),
              destinations: [
                for (final tab in _tabs)
                  NavigationDestination(
                    icon: Semantics(identifier: tab.$1, child: Icon(tab.$3)),
                    label: tab.$2,
                  ),
              ],
            ),
    );
  }
}
