import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhuo_input_mobile/app.dart';
import 'package:zhuo_input_mobile/data/repositories/ime_repository.dart';
import 'package:zhuo_input_mobile/data/services/engine_ffi_service.dart';
import 'package:zhuo_input_mobile/domain/models/ime_models.dart';
import 'package:zhuo_input_mobile/ui/features/keyboard/keyboard_view_model.dart';
import 'package:zhuo_input_mobile/ui/features/keyboard/widgets/key_cap_button.dart';

String _resolveRepoRoot() {
  var dir = Directory.current;
  for (int i = 0; i < 6; i++) {
    if (File('${dir.path}/Cargo.toml').existsSync() &&
        Directory('${dir.path}/crates/zhuo-ffi').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

void main() {
  late String repoRoot;
  late String dictPath;
  late String dylibPath;
  late Directory tmpDir;
  late ImeRepository repository;
  late KeyboardViewModel viewModel;

  setUp(() async {
    repoRoot = _resolveRepoRoot();
    final seedPath = '$repoRoot/build/flutter/seed.zdict';
    final assetSeedPath = '$repoRoot/platforms/flutter/assets/dict/seed.zdict';
    dictPath = File(seedPath).existsSync() ? seedPath : assetSeedPath;
    dylibPath = '$repoRoot/target/release/libzhuo_ffi.dylib';
    tmpDir = Directory.systemTemp.createTempSync('zhuo_flutter_widget_test_');

    repository = ImeRepository(
      ffiService: EngineFfiService(libraryOverridePath: dylibPath),
    );
    final ok = await repository.initializeWithPaths(
      systemDictPath: dictPath,
      userDirPath: tmpDir.path,
    );
    expect(ok, isTrue);
    viewModel = KeyboardViewModel(repository: repository);
  });

  tearDown(() {
    viewModel.dispose();
    repository.dispose();
    if (tmpDir.existsSync()) {
      tmpDir.deleteSync(recursive: true);
    }
  });

  testWidgets(
    '26-key typing, candidate selection, expand sheet, and suppression',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 892));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ZhuoMobileApp(repository: repository, keyboardViewModel: viewModel),
      );
      await tester.pumpAndSettle();

      // Tap n-i-h-a-o on 26-key layout
      for (final letter in <String>['n', 'i', 'h', 'a', 'o']) {
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is KeyCapButton && w.semanticsId == 'key_$letter',
          ),
        );
        await tester.pump();
      }
      expect(viewModel.response.preeditText, "ni'hao");
      expect(find.text('你好'), findsOneWidget);

      // Expand 2D candidate grid & select candidate
      await tester.tap(find.byTooltip('展开更多候选'));
      await tester.pumpAndSettle();
      expect(viewModel.panelMode, KeyboardPanelMode.expandedCandidates);
      expect(find.textContaining('长按可屏蔽误词'), findsOneWidget);

      await tester.tap(find.text('你好').first);
      await tester.pumpAndSettle();
      expect(viewModel.panelMode, KeyboardPanelMode.letters);
      expect(find.textContaining('你好'), findsWidgets);
    },
  );

  testWidgets(
    '9-key T9 typing, 123 symbols, Shift states, and 4 navigation tabs',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 892));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ZhuoMobileApp(repository: repository, keyboardViewModel: viewModel),
      );
      await tester.pumpAndSettle();

      // Shift off -> shifted -> capsLock -> off
      expect(viewModel.shiftState, ShiftState.off);
      final shiftFinder = find.byWidgetPredicate(
        (w) => w is KeyCapButton && w.semanticsId == 'key_shift',
      );
      await tester.tap(shiftFinder);
      await tester.pump();
      expect(viewModel.shiftState, ShiftState.shifted);
      await tester.tap(shiftFinder);
      await tester.pump();
      expect(viewModel.shiftState, ShiftState.capsLock);
      await tester.tap(shiftFinder);
      await tester.pump();
      expect(viewModel.shiftState, ShiftState.off);

      // Switch to 9-key T9 layout
      await tester.tap(find.text('9键'));
      await tester.pumpAndSettle();
      expect(viewModel.layoutMode, SoftKeyboardLayout.t9);

      for (final digit in <String>['6', '4', '4', '2', '6']) {
        viewModel.onLetterOrDigitTap(digit);
      }
      await tester.pump();
      expect(viewModel.t9Syllables, contains('ni'));
      expect(find.text('你好'), findsOneWidget);
      await tester.tap(find.text('你好').first);
      await tester.pump();

      // Switch to 123 symbols and back
      await tester.tap(find.text('123'));
      await tester.pumpAndSettle();
      expect(viewModel.panelMode, KeyboardPanelMode.numericSymbols);
      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      expect(viewModel.panelMode, KeyboardPanelMode.letters);

      // Navigate across all 4 tabs
      await tester.tap(find.text('拼音'));
      await tester.pumpAndSettle();
      expect(find.text('拼音 / 双拼方案'), findsOneWidget);

      await tester.tap(find.text('智能与外观'));
      await tester.pumpAndSettle();
      expect(find.text('智能输入引擎特性'), findsOneWidget);

      await tester.tap(find.text('词库'));
      await tester.pumpAndSettle();
      expect(find.text('自定义短语'), findsOneWidget);

      // Add custom phrase in UI
      await tester.enterText(find.byType(TextField).at(0), 'gh');
      await tester.enterText(
        find.byType(TextField).at(1),
        'https://github.com',
      );
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('https://github.com'), findsOneWidget);
    },
  );
}
