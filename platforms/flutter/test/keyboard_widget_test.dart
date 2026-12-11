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
    final hwModelPath = '$repoRoot/data/compiled/handwriting.zhand';
    dylibPath = '$repoRoot/target/release/libzhuo_ffi.dylib';
    tmpDir = Directory.systemTemp.createTempSync('zhuo_flutter_widget_test_');

    repository = ImeRepository(
      ffiService: EngineFfiService(libraryOverridePath: dylibPath),
    );
    final ok = await repository.initializeWithPaths(
      systemDictPath: dictPath,
      userDirPath: tmpDir.path,
      handwritingModelPath: File(hwModelPath).existsSync() ? hwModelPath : null,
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

      // Expand 2D candidate grid & verify Sogou-style right column actions + select candidate
      await tester.tap(find.byTooltip('展开更多候选'));
      await tester.pumpAndSettle();
      expect(viewModel.panelMode, KeyboardPanelMode.expandedCandidates);
      expect(find.text('返回'), findsOneWidget);
      expect(find.text('重输'), findsOneWidget);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('单字'), findsOneWidget);

      await tester.tap(find.text('你好').first);
      await tester.pumpAndSettle();
      expect(viewModel.panelMode, KeyboardPanelMode.letters);
      expect(find.textContaining('你好'), findsWidgets);
      // Allow the 450 ms stats debounce timer to fire cleanly before test ends.
      await tester.pump(const Duration(milliseconds: 500));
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

      // Switch to 9-key T9 layout via the new circular keyboard-mode picker
      await tester.tap(find.byTooltip('键盘模式'));
      await tester.pumpAndSettle();
      expect(viewModel.panelMode, KeyboardPanelMode.layoutPicker);
      await tester.tap(find.text('拼音九键'));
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

  testWidgets(
    'handwriting pad drawing, undo/clear, candidate commit, and next-word assoc',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 892));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ZhuoMobileApp(repository: repository, keyboardViewModel: viewModel),
      );
      await tester.pumpAndSettle();

      // Switch directly to handwriting layout via the circular keyboard-mode picker.
      await tester.tap(find.byTooltip('键盘模式'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手写输入'));
      await tester.pumpAndSettle();
      expect(viewModel.layoutMode, SoftKeyboardLayout.handwriting);

      final hwPath = '$repoRoot/data/compiled/handwriting.zhand';
      if (!File(hwPath).existsSync()) {
        return;
      }

      // Draw horizontal stroke "+" crossing -> "十"
      viewModel.onHandwritingStrokeStart(const Offset(30, 100));
      viewModel.onHandwritingStrokeUpdate(const Offset(100, 100));
      viewModel.onHandwritingStrokeUpdate(const Offset(170, 100));
      viewModel.onHandwritingStrokeEnd();
      viewModel.onHandwritingStrokeStart(const Offset(100, 30));
      viewModel.onHandwritingStrokeUpdate(const Offset(100, 100));
      viewModel.onHandwritingStrokeUpdate(const Offset(100, 170));
      viewModel.onHandwritingStrokeEnd();
      await tester.pump();

      expect(viewModel.response.candidates.any((c) => c.text == '十'), isTrue);
      expect(find.text('十'), findsWidgets);

      // Undo last stroke -> single stroke ("一") remains recognized
      viewModel.onHandwritingUndoStroke();
      await tester.pump();
      expect(viewModel.response.candidates.any((c) => c.text == '一'), isTrue);

      // Commit top candidate and verify canvas resets cleanly + associative bar works
      await tester.tap(find.text('一').first);
      await tester.pump();
      expect(viewModel.handwritingStrokes, isEmpty);

      // Draw another stroke then clear explicitly (and cancel overlay fade timer).
      viewModel.onHandwritingStrokeStart(const Offset(30, 90));
      viewModel.onHandwritingStrokeUpdate(const Offset(160, 90));
      viewModel.onHandwritingStrokeEnd();
      await tester.pump();
      viewModel.onHandwritingClear();
      await tester.pump(const Duration(milliseconds: 1100));
      expect(viewModel.response.candidates, isEmpty);
    },
  );

  test(
    '50 handwriting stroke updates update handwritingRepaintNotifier with 0 KeyboardViewModel notifications',
    () {
      var vmNotifications = 0;
      var repaintNotifications = 0;
      viewModel.addListener(() => vmNotifications++);
      viewModel.handwritingRepaintNotifier.addListener(
        () => repaintNotifications++,
      );

      viewModel.onHandwritingStrokeStart(const Offset(10, 10));
      expect(vmNotifications, 1);
      vmNotifications = 0;
      final repaintBeforeUpdates = repaintNotifications;

      for (int i = 1; i <= 50; i++) {
        viewModel.onHandwritingStrokeUpdate(
          Offset(10.0 + i * 3.0, 10.0 + i * 2.0),
        );
      }

      expect(vmNotifications, 0);
      expect(repaintNotifications, repaintBeforeUpdates + 50);
      expect(viewModel.rawHandwritingStrokes.single.length, 51);
    },
  );
}
