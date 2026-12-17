import 'package:flutter/material.dart';

import '../data/repositories/ime_repository.dart';
import 'core/zhuo_theme.dart';
import 'core/zhuo_ui_kit.dart';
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

  static const List<
    (String id, String label, IconData icon, IconData selectedIcon)
  >
  _tabs = <(String, String, IconData, IconData)>[
    ('tab_sandbox', '演练', Icons.keyboard_outlined, Icons.keyboard_rounded),
    ('tab_pinyin', '拼音', Icons.translate_outlined, Icons.translate_rounded),
    (
      'tab_smart',
      '智能与外观',
      Icons.auto_awesome_outlined,
      Icons.auto_awesome_rounded,
    ),
    (
      'tab_lexicon',
      '词库',
      Icons.library_books_outlined,
      Icons.library_books_rounded,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final useRail = size.width >= 720.0;
    final isCompactHeight = size.height < 520;
    final zhuo = context.zhuo;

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

    if (useRail) {
      return Scaffold(
        backgroundColor: zhuo.canvas,
        body: SafeArea(
          top: true,
          bottom: false,
          child: Row(
            children: <Widget>[
              _buildRail(context, isCompactHeight),
              VerticalDivider(width: 1, thickness: 0.5, color: zhuo.border),
              Expanded(
                child: Column(
                  children: <Widget>[
                    if (!isCompactHeight)
                      _HomeTopBar(
                        repository: widget.repository,
                        showBrandMark: false,
                      ),
                    Expanded(child: body),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: zhuo.canvas,
      appBar: isCompactHeight
          ? null
          : _HomeTopBar(repository: widget.repository, showBrandMark: true),
      body: SafeArea(top: isCompactHeight, bottom: false, child: body),
      bottomNavigationBar: _buildBottomNav(context, isCompactHeight),
    );
  }

  Widget _buildRail(BuildContext context, bool isCompactHeight) {
    final zhuo = context.zhuo;

    return ColoredBox(
      color: zhuo.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: NavigationRail(
                  selectedIndex: _selectedIndex,
                  labelType: NavigationRailLabelType.all,
                  groupAlignment: isCompactHeight ? 0.0 : -0.88,
                  minWidth: isCompactHeight ? 72 : 84,
                  backgroundColor: zhuo.surface,
                  leading: Padding(
                    padding: EdgeInsets.only(
                      top: isCompactHeight ? 6 : 14,
                      bottom: isCompactHeight ? 6 : 14,
                    ),
                    child: ZhuoBrandMark(size: isCompactHeight ? 26 : 34),
                  ),
                  onDestinationSelected: (idx) =>
                      setState(() => _selectedIndex = idx),
                  destinations: <NavigationRailDestination>[
                    for (final tab in _tabs)
                      NavigationRailDestination(
                        padding: EdgeInsets.symmetric(
                          vertical: isCompactHeight ? 1 : 4,
                        ),
                        icon: Semantics(
                          identifier: tab.$1,
                          child: Icon(tab.$3),
                        ),
                        selectedIcon: Semantics(
                          identifier: tab.$1,
                          child: Icon(tab.$4),
                        ),
                        label: Text(
                          tab.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBottomNav(BuildContext context, bool isCompactHeight) {
    final zhuo = context.zhuo;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: zhuo.surface,
        border: Border(top: BorderSide(color: zhuo.border, width: 0.5)),
      ),
      child: NavigationBar(
        height: isCompactHeight ? 54 : 66,
        selectedIndex: _selectedIndex,
        onDestinationSelected: (idx) => setState(() => _selectedIndex = idx),
        destinations: <NavigationDestination>[
          for (final tab in _tabs)
            NavigationDestination(
              icon: Semantics(identifier: tab.$1, child: Icon(tab.$3)),
              selectedIcon: Semantics(identifier: tab.$1, child: Icon(tab.$4)),
              label: tab.$2,
            ),
        ],
      ),
    );
  }
}

class _HomeTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _HomeTopBar({required this.repository, required this.showBrandMark});

  final ImeRepository repository;
  final bool showBrandMark;

  static const double _barHeight = 56;

  @override
  Size get preferredSize => const Size.fromHeight(_barHeight + 1);

  @override
  Widget build(BuildContext context) {
    final zhuo = context.zhuo;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) {
        final isReady = repository.isReady;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: zhuo.surface,
            border: Border(bottom: BorderSide(color: zhuo.border, width: 0.5)),
          ),
          child: SafeArea(
            top: showBrandMark,
            bottom: false,
            child: SizedBox(
              height: _barHeight,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: showBrandMark ? 16 : 20,
                ),
                child: Row(
                  children: <Widget>[
                    if (showBrandMark) ...[
                      const ZhuoBrandMark(size: 30),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(
                        '卓输入法',
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.35,
                          color: zhuo.inkPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      flex: 0,
                      child: ZhuoStatusPill(
                        label: isReady ? '本地引擎' : '词库加载中',
                        color: isReady ? zhuo.success : zhuo.warning,
                        showDot: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
