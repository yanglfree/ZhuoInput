import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhuo_input_mobile/data/services/engine_ffi_service.dart';
import 'package:zhuo_input_mobile/domain/models/ime_models.dart';
import 'package:zhuo_input_mobile/domain/models/mobile_config.dart';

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
  late EngineFfiService engine;

  setUpAll(() {
    repoRoot = _resolveRepoRoot();
    final seedPath = '$repoRoot/build/flutter/seed.zdict';
    final assetSeedPath = '$repoRoot/platforms/flutter/assets/dict/seed.zdict';
    dictPath = File(seedPath).existsSync() ? seedPath : assetSeedPath;
    dylibPath = '$repoRoot/target/release/libzhuo_ffi.dylib';
  });

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('zhuo_flutter_ffi_test_');
    engine = EngineFfiService(libraryOverridePath: dylibPath);
    final ok = engine.init(systemDictPath: dictPath, userDataDir: tmpDir.path);
    expect(ok, isTrue);
  });

  tearDown(() {
    engine.dispose();
    if (tmpDir.existsSync()) {
      tmpDir.deleteSync(recursive: true);
    }
  });

  test('full pinyin sentence decoding and progressive segment locking', () {
    late EngineKeyResponse res;
    for (final ch in 'jintiantianqizhenbucuo'.split('')) {
      res = engine.processChar(ch);
    }
    expect(res.candidates.first.text, '今天天气真不错');
    res = engine.selectCandidateAt(0);
    expect(res.commitText, '今天天气真不错');

    // Progressive segment locking: jintiantianqi -> select "今天" -> "天气"
    for (final ch in 'jintiantianqi'.split('')) {
      res = engine.processChar(ch);
    }
    final jintianIdx = res.candidates.indexWhere((c) => c.text == '今天');
    expect(jintianIdx, greaterThanOrEqualTo(0));
    final locked = engine.selectCandidateInPage(jintianIdx);
    expect(locked.commitText, isNull);
    expect(locked.preeditText, startsWith('今天 '));
    expect(locked.candidates.first.text, '天气');
  });

  test('shuangpin schemas and fuzzy pinyin work across FFI', () {
    for (final schema in <PinyinSchemaOption>[
      PinyinSchemaOption.xiaohe,
      PinyinSchemaOption.ziranma,
      PinyinSchemaOption.sogou,
      PinyinSchemaOption.microsoft,
    ]) {
      engine.resetSession();
      final cfg = ZhuoMobileConfig(pinyinSchema: schema);
      expect(engine.applyConfigJson(cfg.toJsonString()), isTrue);
      // vsgo -> zhongguo ("中国") in Xiaohe/Ziranma/Sogou/Microsoft
      var res = engine.processChar('v');
      res = engine.processChar('s');
      res = engine.processChar('g');
      res = engine.processChar('o');
      expect(
        res.candidates.any((c) => c.text == '中国'),
        isTrue,
        reason: 'Expected 中国 for ${schema.wireValue}',
      );
    }

    // ZhinengABC Shuangpin: "ni" -> "你"
    engine.resetSession();
    expect(
      engine.applyConfigJson(
        const ZhuoMobileConfig(
          pinyinSchema: PinyinSchemaOption.zhinengAbc,
        ).toJsonString(),
      ),
      isTrue,
    );
    engine.processChar('n');
    final abcRes = engine.processChar('i');
    expect(abcRes.candidates, isNotEmpty);

    // Fuzzy z=zh: "zongguo" -> "中国"
    engine.resetSession();
    expect(
      engine.applyConfigJson(
        const ZhuoMobileConfig(
          pinyinSchema: PinyinSchemaOption.fullPinyin,
          fuzzyFlags: 1 << 0,
        ).toJsonString(),
      ),
      isTrue,
    );
    var fzRes = engine.processChar('z');
    for (final ch in 'ongguo'.split('')) {
      fzRes = engine.processChar(ch);
    }
    expect(fzRes.candidates.any((c) => c.text == '中国'), isTrue);
  });

  test(
    'T9 multi-digit, syllable rail, filtering, and separator work end-to-end',
    () {
      engine.setT9Mode(true);
      var res = engine.processChar('6');
      expect(res.consumed, isTrue);
      expect(res.commitText, isNull);
      expect(res.candidates, isNotEmpty);
      expect(RegExp(r'\d').hasMatch(res.preeditText), isFalse);
      for (final d in <String>['4', '4', '2', '6']) {
        res = engine.processChar(d);
      }
      expect(res.candidates.first.text, '你好');
      expect(res.preeditText, "ni'hao");
      final syls = engine.getT9Syllables();
      expect(syls, contains('ni'));

      if (syls.contains('mi')) {
        final filtered = engine.filterT9Syllable('mi');
        expect(filtered.candidates, isNotEmpty);
        final reset = engine.filterT9Syllable('mi');
        expect(reset.candidates.first.text, '你好');
      }

      // Commit and test T9 '1' separator: 94126 -> xi'an ("西安")
      engine.selectCandidateAt(0);
      for (final d in <String>['9', '4', '1', '2', '6']) {
        res = engine.processChar(d);
      }
      expect(res.preeditText, contains("'"));
      expect(res.candidates.first.text, '西安');
    },
  );

  test(
    'v-mode, macros, smart numeric punct, peek/suppress/caret, and lexicon APIs',
    () {
      // v-mode calculator
      var res = engine.processChar('v');
      for (final ch in '(12+34)*5'.split('')) {
        res = engine.processChar(ch);
      }
      expect(res.candidates.first.text, '230');
      engine.resetSession();

      // macro rq
      engine.processChar('r');
      res = engine.processChar('q');
      expect(
        res.candidates.first.text,
        matches(RegExp(r'\d{4}年\d{1,2}月\d{1,2}日')),
      );
      expect(
        res.candidates.any(
          (c) => RegExp(r'\d{4}-\d{2}-\d{2}').hasMatch(c.text),
        ),
        isTrue,
      );
      engine.resetSession();

      // smart numeric punctuation: '3' followed by '.' stays ASCII '.'
      final d3 = engine.processChar('3');
      expect(d3.consumed, isFalse);
      final dot = engine.processChar('.');
      expect(dot.consumed, isFalse);

      // peekCandidates, moveCaret, suppressCandidateAt
      for (final ch in 'nihao'.split('')) {
        res = engine.processChar(ch);
      }
      expect(engine.totalCandidates(), greaterThanOrEqualTo(1));
      final peeked = engine.peekCandidates(offset: 0, limit: 20);
      expect(peeked.first.text, '你好');

      final moved = engine.moveCaret(-1);
      expect(moved.preeditCaretUtf16, lessThan(res.preeditCaretUtf16));

      final suppressed = engine.suppressCandidateAt(0);
      expect(suppressed.hudBadge, contains('已删:你好'));
      expect(
        engine.peekCandidates(offset: 0, limit: 20).any((c) => c.text == '你好'),
        isFalse,
      );
      engine.resetSession();

      // Custom phrases, stats, export, reset
      expect(engine.reloadCustomPhrases('yx\tme@youdroid.top\t1\n'), isTrue);
      final cp = engine.processChar('y');
      expect(cp.candidates, isNotEmpty);
      final cp2 = engine.processChar('x');
      expect(cp2.candidates.first.text, 'me@youdroid.top');
      engine.resetSession();

      final stats = engine.getStats();
      expect(stats.systemEntries, greaterThan(100));
      expect(stats.customPhrases, 1);

      final cfgRaw = engine.getConfigJson();
      expect(cfgRaw, isNotNull);
      expect(jsonDecode(cfgRaw!), isA<Map<String, dynamic>>());

      expect(engine.exportUserTsv(), isNotNull);
      expect(engine.resetUserDict(), isTrue);
    },
  );

  test(
    'handwriting recognition, pinyin comments, and associative prediction',
    () {
      final hwPath = '$repoRoot/data/compiled/handwriting.zhand';
      if (!File(hwPath).existsSync()) {
        return;
      }
      expect(engine.loadHandwritingModel(hwPath), isTrue);
      expect(engine.hasHandwritingModel(), isTrue);

      // Single horizontal stroke -> "一" with pinyin comment
      final yi = engine.recognizeHandwriting(<List<Offset>>[
        const <Offset>[Offset(20, 100), Offset(100, 100), Offset(180, 100)],
      ]);
      expect(yi.candidates.any((c) => c.text == '一'), isTrue);
      final yiCand = yi.candidates.firstWhere((c) => c.text == '一');
      expect(yiCand.comment, isNotEmpty);

      // Two crossing strokes -> "十"
      final shi = engine.recognizeHandwriting(<List<Offset>>[
        const <Offset>[Offset(30, 100), Offset(100, 100), Offset(170, 100)],
        const <Offset>[Offset(100, 30), Offset(100, 100), Offset(100, 170)],
      ]);
      expect(shi.candidates.any((c) => c.text == '十'), isTrue);

      final shiIdx = shi.candidates.indexWhere((c) => c.text == '十');
      final committed = engine.commitHandwritingCandidate(shiIdx);
      expect(committed.commitText, '十');

      // Associative next-word predictions after committing "中"
      final assoc = engine.predictNext('中');
      expect(assoc.candidates, isNotEmpty);
    },
  );
}
