import 'dart:convert';
import 'dart:ffi';
import 'dart:ui' show Offset;

import 'package:ffi/ffi.dart';

import '../../domain/models/ime_models.dart';
import '../ffi/zhuo_ffi_bindings.dart';
import '../ffi/zhuo_library_loader.dart';

/// Manages the native Rust `ZhuoEngine` and `ZhuoSession` lifecycle via `dart:ffi`.
class EngineFfiService {
  EngineFfiService({String? libraryOverridePath})
    : _bindings = ZhuoFfiBindings(
        openZhuoFfiLibrary(overridePath: libraryOverridePath),
      );

  final ZhuoFfiBindings _bindings;
  Pointer<ZhuoEngineOpaque> _engine = nullptr;
  Pointer<ZhuoSessionOpaque> _session = nullptr;

  Pointer<ZhuoKeyEventNative>? _scratchEvent;
  Pointer<ZhuoKeyResultNative>? _scratchResult;
  Pointer<Uint32>? _scratchCount;

  bool get isInitialized => _engine != nullptr && _session != nullptr;

  /// Opens the engine from `systemDictPath` and `userDataDir`. Returns true on success.
  bool init({required String systemDictPath, required String userDataDir}) {
    dispose();

    final cDict = systemDictPath.toNativeUtf8();
    final cDir = userDataDir.toNativeUtf8();
    try {
      _engine = _bindings.engineNew(cDict, cDir);
    } finally {
      calloc.free(cDict);
      calloc.free(cDir);
    }
    if (_engine == nullptr) {
      return false;
    }

    _session = _bindings.sessionNew(_engine);
    if (_session == nullptr) {
      _bindings.engineFree(_engine);
      _engine = nullptr;
      return false;
    }

    _scratchEvent = calloc<ZhuoKeyEventNative>();
    _scratchResult = calloc<ZhuoKeyResultNative>();
    _scratchCount = calloc<Uint32>();
    return true;
  }

  void dispose() {
    if (_session != nullptr) {
      _bindings.sessionFree(_session);
      _session = nullptr;
    }
    if (_engine != nullptr) {
      _bindings.engineFree(_engine);
      _engine = nullptr;
    }
    if (_scratchEvent != null) {
      calloc.free(_scratchEvent!);
      _scratchEvent = nullptr;
    }
    if (_scratchResult != null) {
      calloc.free(_scratchResult!);
      _scratchResult = nullptr;
    }
    if (_scratchCount != null) {
      calloc.free(_scratchCount!);
      _scratchCount = nullptr;
    }
  }

  EngineKeyResponse activate(String appId) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final cApp = appId.toNativeUtf8();
    final res = _scratchResult!;
    try {
      final ok = _bindings.sessionActivate(_session, cApp, res);
      return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
    } finally {
      calloc.free(cApp);
    }
  }

  String? deactivate() {
    if (!isInitialized) return null;
    final ptr = _bindings.sessionDeactivate(_session);
    return _consumeOwnedUtf8(ptr);
  }

  void resetSession() {
    if (!isInitialized) return;
    _bindings.sessionReset(_session);
  }

  void setT9Mode(bool enabled) {
    if (!isInitialized) return;
    _bindings.sessionSetT9(_session, enabled);
  }

  EngineKeyResponse processChar(
    String ch, {
    int modifiers = 0,
    int kind = ZhuoKeyEventKindCode.keyDown,
  }) {
    final codeUnit = ch.runes.isEmpty ? 0 : ch.runes.first;
    return processMobileKey(
      rawKeycode: ZhuoMobileKeyCode.char,
      unicode: codeUnit,
      modifiers: modifiers,
      kind: kind,
    );
  }

  EngineKeyResponse processMobileKey({
    required int rawKeycode,
    int unicode = 0,
    int modifiers = 0,
    int kind = ZhuoKeyEventKindCode.keyDown,
  }) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final now = DateTime.now();
    final ev = _scratchEvent!;
    final res = _scratchResult!;
    ev.ref.platform = ZhuoPlatformCode.mobile;
    ev.ref.kind = kind;
    ev.ref.rawKeycode = rawKeycode;
    ev.ref.unicode = unicode;
    ev.ref.modifiers = modifiers;
    ev.ref.timestampMs = now.millisecondsSinceEpoch;
    ev.ref.tzOffsetMinutes = now.timeZoneOffset.inMinutes;

    final ok = _bindings.sessionProcessKey(_session, ev, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse selectCandidateInPage(int indexInPage) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionSelectCandidate(_session, indexInPage, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse selectCandidateAt(int globalIndex) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionSelectCandidateAt(_session, globalIndex, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse suppressCandidateAt(int globalIndex) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionSuppressCandidateAt(_session, globalIndex, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse stepPage(bool forward) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionStepPage(_session, forward, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse toggleInputMode() {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionToggleInputMode(_session, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse toggleCharset() {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionToggleCharset(_session, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse togglePunctuation() {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionTogglePunctuation(_session, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse moveCaret(int delta, {bool bySyllable = false}) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionMoveCaret(_session, delta, bySyllable, res);
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  int totalCandidates() {
    if (!isInitialized) return 0;
    return _bindings.sessionTotalCandidates(_session);
  }

  List<CandidateItem> peekCandidates({int offset = 0, int limit = 256}) {
    if (!isInitialized || limit <= 0) return const <CandidateItem>[];
    final outCount = _scratchCount!;
    outCount.value = 0;
    final ptr = _bindings.sessionPeekCandidates(
      _session,
      offset,
      limit,
      outCount,
    );
    final count = outCount.value;
    if (ptr == nullptr || count == 0) {
      return const <CandidateItem>[];
    }
    final list = <CandidateItem>[];
    for (int i = 0; i < count; i++) {
      final entry = (ptr + i).ref;
      list.add(
        CandidateItem(
          index: offset + i,
          text: _readUtf8(entry.text) ?? '',
          comment: _readUtf8(entry.comment) ?? '',
        ),
      );
    }
    return list;
  }

  List<String> getT9Syllables() {
    if (!isInitialized) return const <String>[];
    final jsonStr = _consumeOwnedUtf8(
      _bindings.sessionGetT9SyllablesJson(_session),
    );
    if (jsonStr == null || jsonStr.isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is List) {
        return decoded.whereType<String>().toList();
      }
    } catch (_) {}
    return const <String>[];
  }

  EngineKeyResponse filterT9Syllable(String? syllable) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final Pointer<Utf8> cSyl = syllable == null
        ? nullptr
        : syllable.toNativeUtf8();
    try {
      final ok = _bindings.sessionFilterT9Syllable(_session, cSyl, res);
      return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
    } finally {
      if (cSyl != nullptr) {
        calloc.free(cSyl);
      }
    }
  }

  bool loadHandwritingModel(String modelPath) {
    if (!isInitialized || modelPath.isEmpty) return false;
    final cPath = modelPath.toNativeUtf8();
    try {
      return _bindings.engineLoadHandwritingModel(_engine, cPath);
    } finally {
      calloc.free(cPath);
    }
  }

  bool hasHandwritingModel() {
    if (!isInitialized) return false;
    return _bindings.engineHasHandwritingModel(_engine);
  }

  EngineKeyResponse recognizeHandwriting(List<List<Offset>> strokes) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final validStrokes = strokes.where((s) => s.isNotEmpty).toList();
    if (validStrokes.isEmpty) {
      final ok = _bindings.sessionRecognizeHandwriting(
        _session,
        nullptr,
        nullptr,
        0,
        res,
      );
      return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
    }

    final strokeCount = validStrokes.length;
    var totalPts = 0;
    for (final s in validStrokes) {
      totalPts += s.length;
    }

    final xyPtr = calloc<Float>(totalPts * 2);
    final lenPtr = calloc<Uint32>(strokeCount);
    try {
      var ptOffset = 0;
      for (var i = 0; i < strokeCount; i++) {
        final stroke = validStrokes[i];
        lenPtr[i] = stroke.length;
        for (final pt in stroke) {
          xyPtr[ptOffset * 2] = pt.dx;
          xyPtr[ptOffset * 2 + 1] = pt.dy;
          ptOffset += 1;
        }
      }
      final ok = _bindings.sessionRecognizeHandwriting(
        _session,
        xyPtr,
        lenPtr,
        strokeCount,
        res,
      );
      return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
    } finally {
      calloc.free(xyPtr);
      calloc.free(lenPtr);
    }
  }

  EngineKeyResponse commitHandwritingCandidate(int globalIndex) {
    if (!isInitialized || globalIndex < 0) return EngineKeyResponse.empty();
    final res = _scratchResult!;
    final ok = _bindings.sessionCommitHandwritingCandidate(
      _session,
      globalIndex,
      res,
    );
    return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
  }

  EngineKeyResponse predictNext(String contextText) {
    if (!isInitialized) return EngineKeyResponse.empty();
    final cCtx = contextText.toNativeUtf8();
    final res = _scratchResult!;
    try {
      final ok = _bindings.sessionPredictNext(_session, cCtx, res);
      return ok ? _readResult(res.ref) : EngineKeyResponse.empty();
    } finally {
      calloc.free(cCtx);
    }
  }

  String? getConfigJson() {
    if (!isInitialized) return null;
    return _consumeOwnedUtf8(_bindings.engineGetConfigJson(_engine));
  }

  bool applyConfigJson(String json) {
    if (!isInitialized) return false;
    final cJson = json.toNativeUtf8();
    try {
      return _bindings.engineSetConfigJson(_engine, cJson);
    } finally {
      calloc.free(cJson);
    }
  }

  bool reloadCustomPhrases(String tsv) {
    if (!isInitialized) return false;
    final cTsv = tsv.toNativeUtf8();
    try {
      return _bindings.engineReloadCustomPhrases(_engine, cTsv);
    } finally {
      calloc.free(cTsv);
    }
  }

  Map<String, dynamic> importLexiconFile(String filePath) {
    if (!isInitialized) {
      return <String, dynamic>{'ok': false, 'error': '引擎尚未初始化'};
    }
    final cPath = filePath.toNativeUtf8();
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final ptr = _bindings.engineImportFile(_engine, cPath, nowMs);
      final raw = _consumeOwnedUtf8(ptr);
      if (raw == null || raw.isEmpty) {
        return <String, dynamic>{'ok': false, 'error': '导入返回为空'};
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return <String, dynamic>{'ok': false, 'error': raw};
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': e.toString()};
    } finally {
      calloc.free(cPath);
    }
  }

  DictionaryStats getStats() {
    if (!isInitialized) return const DictionaryStats();
    final raw = _consumeOwnedUtf8(_bindings.engineGetStatsJson(_engine));
    if (raw == null || raw.isEmpty) return const DictionaryStats();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return DictionaryStats.fromJson(decoded);
      }
    } catch (_) {}
    return const DictionaryStats();
  }

  String? exportUserTsv() {
    if (!isInitialized) return null;
    return _consumeOwnedUtf8(_bindings.engineExportUserTsv(_engine));
  }

  bool resetUserDict() {
    if (!isInitialized) return false;
    return _bindings.engineResetUserDict(_engine);
  }

  bool flushUserDict() {
    if (!isInitialized) return false;
    return _bindings.engineFlushUserDict(_engine);
  }

  EngineKeyResponse _readResult(ZhuoKeyResultNative r) {
    final cands = <CandidateItem>[];
    if (r.candidates != nullptr && r.candidateCount > 0) {
      for (int i = 0; i < r.candidateCount; i++) {
        final item = (r.candidates + i).ref;
        cands.add(
          CandidateItem(
            index: i,
            text: _readUtf8(item.text) ?? '',
            comment: _readUtf8(item.comment) ?? '',
          ),
        );
      }
    }
    return EngineKeyResponse(
      consumed: r.consumed,
      commitText: r.hasCommit ? _readUtf8(r.commitText) : null,
      preeditText: _readUtf8(r.preeditText) ?? '',
      preeditCaretUtf16: r.preeditCaretUtf16,
      candidates: cands,
      highlightedIndex: r.highlightedIndex,
      pageIndex: r.pageIndex,
      totalPages: r.totalPages,
      hasPrevPage: r.hasPrevPage,
      hasNextPage: r.hasNextPage,
      isChineseMode: r.inputMode == 0,
      isChinesePunct: r.punctuationMode == 0,
      isTraditional: r.charsetMode == 1,
      hudBadge: _readUtf8(r.hudBadge),
    );
  }

  String? _readUtf8(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return null;
    try {
      return ptr.toDartString();
    } catch (_) {
      return null;
    }
  }

  String? _consumeOwnedUtf8(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return null;
    try {
      return ptr.toDartString();
    } catch (_) {
      return null;
    } finally {
      _bindings.stringFree(ptr);
    }
  }
}
