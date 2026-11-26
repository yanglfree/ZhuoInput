import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'app.dart';
import 'data/repositories/ime_repository.dart';
import 'ui/features/keyboard/keyboard_view_model.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Ensure the semantic tree is active immediately on mobile simulators for accessibility QA.
  SemanticsBinding.instance.ensureSemantics();

  final repository = ImeRepository();
  final keyboardViewModel = KeyboardViewModel(repository: repository);
  unawaited(repository.initialize());

  runApp(
    ZhuoMobileApp(repository: repository, keyboardViewModel: keyboardViewModel),
  );
}
