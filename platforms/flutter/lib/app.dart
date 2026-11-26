import 'package:flutter/material.dart';

import 'data/repositories/ime_repository.dart';
import 'ui/core/zhuo_theme.dart';
import 'ui/features/keyboard/keyboard_view_model.dart';
import 'ui/home_shell.dart';

class ZhuoMobileApp extends StatelessWidget {
  const ZhuoMobileApp({
    super.key,
    required this.repository,
    required this.keyboardViewModel,
  });

  final ImeRepository repository;
  final KeyboardViewModel keyboardViewModel;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '卓输入法',
      debugShowCheckedModeBanner: false,
      theme: ZhuoTheme.light(),
      darkTheme: ZhuoTheme.dark(),
      themeMode: ThemeMode.system,
      home: HomeShell(
        repository: repository,
        keyboardViewModel: keyboardViewModel,
      ),
    );
  }
}
