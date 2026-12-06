import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhuo_input_mobile/app.dart';
import 'package:zhuo_input_mobile/data/repositories/ime_repository.dart';
import 'package:zhuo_input_mobile/data/services/engine_ffi_service.dart';
import 'package:zhuo_input_mobile/domain/models/ime_models.dart';
import 'package:zhuo_input_mobile/ui/features/keyboard/keyboard_view_model.dart';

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
  late String dictPath;
  late String dylibPath;
  late Directory tmpDir;
  late ImeRepository repository;
  late KeyboardViewModel viewModel;

  setUp(() async {
    final repoRoot = _resolveRepoRoot();
    final seedPath = '$repoRoot/build/flutter/seed.zdict';
    final assetSeedPath = '$repoRoot/platforms/flutter/assets/dict/seed.zdict';
    dictPath = File(seedPath).existsSync() ? seedPath : assetSeedPath;
    dylibPath = '$repoRoot/target/release/libzhuo_ffi.dylib';
    tmpDir = Directory.systemTemp.createTempSync('zhuo_flutter_resp_test_');

    repository = ImeRepository(
      ffiService: EngineFfiService(libraryOverridePath: dylibPath),
    );
    await repository.initializeWithPaths(
      systemDictPath: dictPath,
      userDirPath: tmpDir.path,
    );
    viewModel = KeyboardViewModel(repository: repository);
  });

  tearDown(() {
    viewModel.dispose();
    repository.dispose();
    if (tmpDir.existsSync()) {
      tmpDir.deleteSync(recursive: true);
    }
  });

  final matrix = <(String, Size, double)>[
    ('compact_phone_portrait', const Size(360, 780), 1.0),
    ('large_phone_portrait', const Size(430, 930), 1.2),
    ('phone_landscape', const Size(844, 390), 1.0),
    ('tablet_portrait', const Size(768, 1024), 1.2),
    ('tablet_landscape', const Size(1024, 768), 1.5),
  ];

  for (final item in matrix) {
    testWidgets(
      'responsive layout has zero overflow on ${item.$1} (textScale=${item.$3})',
      (tester) async {
        final errors = <FlutterErrorDetails>[];
        final oldHandler = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details);
        };
        addTearDown(() => FlutterError.onError = oldHandler);

        await tester.binding.setSurfaceSize(item.$2);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: item.$2,
              textScaler: TextScaler.linear(item.$3),
            ),
            child: ZhuoMobileApp(
              repository: repository,
              keyboardViewModel: viewModel,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify adaptive navigation shell (NavigationRail on width >= 720, NavigationBar below).
        if (item.$2.width >= 720) {
          expect(find.byType(NavigationRail), findsOneWidget);
        } else {
          expect(find.byType(NavigationBar), findsOneWidget);
        }

        // Exercise composing, T9, and handwriting modes in this viewport size too
        for (final ch in <String>['n', 'i', 'h', 'a', 'o']) {
          viewModel.onLetterOrDigitTap(ch);
        }
        await tester.pump();
        viewModel.setLayoutMode(SoftKeyboardLayout.t9);
        await tester.pump();
        viewModel.onLetterOrDigitTap('6');
        viewModel.onLetterOrDigitTap('4');
        await tester.pump();
        viewModel.setLayoutMode(SoftKeyboardLayout.handwriting);
        await tester.pump();

        expect(
          errors,
          isEmpty,
          reason: errors.map((e) => e.exceptionAsString()).join('\n'),
        );
      },
    );
  }
}
