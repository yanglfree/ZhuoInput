import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Platform identifier constants matching `ZhuoPlatform` in `zhuo_ffi.h`.
abstract final class ZhuoPlatformCode {
  static const int macos = 0;
  static const int windows = 1;
  static const int harmony = 2;
  static const int mobile = 3;
}

/// Key event kinds matching `ZhuoKeyEventKind` in `zhuo_ffi.h`.
abstract final class ZhuoKeyEventKindCode {
  static const int keyDown = 0;
  static const int keyUp = 1;
  static const int flagsChanged = 2;
}

/// Modifier bitmasks matching `ZHUO_MOD_*` in `zhuo_ffi.h`.
abstract final class ZhuoModMask {
  static const int shift = 1 << 0;
  static const int control = 1 << 1;
  static const int alt = 1 << 2;
  static const int meta = 1 << 3;
  static const int capsLock = 1 << 4;
}

/// Mobile normalized keycodes matching `from_mobile_keycode` in `keymap.rs`.
abstract final class ZhuoMobileKeyCode {
  static const int char = 0;
  static const int backspace = 1;
  static const int delete = 2;
  static const int enter = 3;
  static const int escape = 4;
  static const int tab = 5;
  static const int space = 6;
  static const int left = 7;
  static const int right = 8;
  static const int up = 9;
  static const int down = 10;
  static const int home = 11;
  static const int end = 12;
  static const int pageUp = 13;
  static const int pageDown = 14;
  static const int shiftLeft = 15;
  static const int capsLock = 16;
}

final class ZhuoEngineOpaque extends Opaque {}

final class ZhuoSessionOpaque extends Opaque {}

final class ZhuoKeyEventNative extends Struct {
  @Uint8()
  external int platform;

  @Uint8()
  external int kind;

  @Uint32()
  external int rawKeycode;

  @Uint32()
  external int unicode;

  @Uint32()
  external int modifiers;

  @Uint64()
  external int timestampMs;

  @Int16()
  external int tzOffsetMinutes;
}

final class ZhuoCandidateCNative extends Struct {
  external Pointer<Utf8> text;
  external Pointer<Utf8> comment;
}

final class ZhuoKeyResultNative extends Struct {
  @Bool()
  external bool consumed;

  @Bool()
  external bool hasCommit;

  external Pointer<Utf8> commitText;
  external Pointer<Utf8> preeditText;

  @Uint32()
  external int preeditCaretUtf16;

  external Pointer<ZhuoCandidateCNative> candidates;

  @Uint32()
  external int candidateCount;

  @Uint32()
  external int highlightedIndex;

  @Uint32()
  external int pageIndex;

  @Uint32()
  external int totalPages;

  @Bool()
  external bool hasPrevPage;

  @Bool()
  external bool hasNextPage;

  @Uint8()
  external int inputMode;

  @Uint8()
  external int punctuationMode;

  @Uint8()
  external int charsetMode;

  external Pointer<Utf8> hudBadge;
}

typedef ZhuoEngineNewC =
    Pointer<ZhuoEngineOpaque> Function(
      Pointer<Utf8> systemDictPath,
      Pointer<Utf8> userDataDir,
    );
typedef ZhuoEngineNewDart =
    Pointer<ZhuoEngineOpaque> Function(
      Pointer<Utf8> systemDictPath,
      Pointer<Utf8> userDataDir,
    );

typedef ZhuoEngineFreeC = Void Function(Pointer<ZhuoEngineOpaque> engine);
typedef ZhuoEngineFreeDart = void Function(Pointer<ZhuoEngineOpaque> engine);

typedef ZhuoEngineGetJsonC =
    Pointer<Utf8> Function(Pointer<ZhuoEngineOpaque> engine);
typedef ZhuoEngineGetJsonDart =
    Pointer<Utf8> Function(Pointer<ZhuoEngineOpaque> engine);

typedef ZhuoEngineSetStrC =
    Bool Function(Pointer<ZhuoEngineOpaque> engine, Pointer<Utf8> str);
typedef ZhuoEngineSetStrDart =
    bool Function(Pointer<ZhuoEngineOpaque> engine, Pointer<Utf8> str);

typedef ZhuoEngineImportFileC =
    Pointer<Utf8> Function(
      Pointer<ZhuoEngineOpaque> engine,
      Pointer<Utf8> filePath,
      Uint64 nowMs,
    );
typedef ZhuoEngineImportFileDart =
    Pointer<Utf8> Function(
      Pointer<ZhuoEngineOpaque> engine,
      Pointer<Utf8> filePath,
      int nowMs,
    );

typedef ZhuoEngineBoolOpC = Bool Function(Pointer<ZhuoEngineOpaque> engine);
typedef ZhuoEngineBoolOpDart = bool Function(Pointer<ZhuoEngineOpaque> engine);

typedef ZhuoStringFreeC = Void Function(Pointer<Utf8> ptr);
typedef ZhuoStringFreeDart = void Function(Pointer<Utf8> ptr);

typedef ZhuoSessionNewC =
    Pointer<ZhuoSessionOpaque> Function(Pointer<ZhuoEngineOpaque> engine);
typedef ZhuoSessionNewDart =
    Pointer<ZhuoSessionOpaque> Function(Pointer<ZhuoEngineOpaque> engine);

typedef ZhuoSessionFreeC = Void Function(Pointer<ZhuoSessionOpaque> session);
typedef ZhuoSessionFreeDart = void Function(Pointer<ZhuoSessionOpaque> session);

typedef ZhuoSessionProcessKeyC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<ZhuoKeyEventNative> event,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionProcessKeyDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<ZhuoKeyEventNative> event,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionActivateC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Utf8> appId,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionActivateDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Utf8> appId,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionDeactivateC =
    Pointer<Utf8> Function(Pointer<ZhuoSessionOpaque> session);
typedef ZhuoSessionDeactivateDart =
    Pointer<Utf8> Function(Pointer<ZhuoSessionOpaque> session);

typedef ZhuoSessionResetC = Void Function(Pointer<ZhuoSessionOpaque> session);
typedef ZhuoSessionResetDart =
    void Function(Pointer<ZhuoSessionOpaque> session);

typedef ZhuoSessionSelectC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Uint32 index,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionSelectDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      int index,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionStepPageC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Bool forward,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionStepPageDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      bool forward,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionToggleC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionToggleDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionSetT9C =
    Void Function(Pointer<ZhuoSessionOpaque> session, Bool enabled);
typedef ZhuoSessionSetT9Dart =
    void Function(Pointer<ZhuoSessionOpaque> session, bool enabled);

typedef ZhuoSessionTotalCandidatesC =
    Uint32 Function(Pointer<ZhuoSessionOpaque> session);
typedef ZhuoSessionTotalCandidatesDart =
    int Function(Pointer<ZhuoSessionOpaque> session);

typedef ZhuoSessionPeekCandidatesC =
    Pointer<ZhuoCandidateCNative> Function(
      Pointer<ZhuoSessionOpaque> session,
      Uint32 offset,
      Uint32 limit,
      Pointer<Uint32> outCount,
    );
typedef ZhuoSessionPeekCandidatesDart =
    Pointer<ZhuoCandidateCNative> Function(
      Pointer<ZhuoSessionOpaque> session,
      int offset,
      int limit,
      Pointer<Uint32> outCount,
    );

typedef ZhuoSessionMoveCaretC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Int32 delta,
      Bool bySyllable,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionMoveCaretDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      int delta,
      bool bySyllable,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionGetT9SyllablesC =
    Pointer<Utf8> Function(Pointer<ZhuoSessionOpaque> session);
typedef ZhuoSessionGetT9SyllablesDart =
    Pointer<Utf8> Function(Pointer<ZhuoSessionOpaque> session);

typedef ZhuoSessionFilterT9SyllableC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Utf8> syllable,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionFilterT9SyllableDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Utf8> syllable,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionRecognizeHandwritingC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Float> xyPoints,
      Pointer<Uint32> strokeLengths,
      Uint32 strokeCount,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionRecognizeHandwritingDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Float> xyPoints,
      Pointer<Uint32> strokeLengths,
      int strokeCount,
      Pointer<ZhuoKeyResultNative> outResult,
    );

typedef ZhuoSessionPredictNextC =
    Bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Utf8> contextText,
      Pointer<ZhuoKeyResultNative> outResult,
    );
typedef ZhuoSessionPredictNextDart =
    bool Function(
      Pointer<ZhuoSessionOpaque> session,
      Pointer<Utf8> contextText,
      Pointer<ZhuoKeyResultNative> outResult,
    );

/// Thin Dart FFI lookup wrapper for `zhuo_ffi.h`.
class ZhuoFfiBindings {
  ZhuoFfiBindings(DynamicLibrary lib)
    : engineNew = lib.lookupFunction<ZhuoEngineNewC, ZhuoEngineNewDart>(
        'zhuo_engine_new',
      ),
      engineFree = lib.lookupFunction<ZhuoEngineFreeC, ZhuoEngineFreeDart>(
        'zhuo_engine_free',
      ),
      engineGetConfigJson = lib
          .lookupFunction<ZhuoEngineGetJsonC, ZhuoEngineGetJsonDart>(
            'zhuo_engine_get_config_json',
          ),
      engineSetConfigJson = lib
          .lookupFunction<ZhuoEngineSetStrC, ZhuoEngineSetStrDart>(
            'zhuo_engine_set_config_json',
          ),
      engineReloadCustomPhrases = lib
          .lookupFunction<ZhuoEngineSetStrC, ZhuoEngineSetStrDart>(
            'zhuo_engine_reload_custom_phrases',
          ),
      engineImportFile = lib
          .lookupFunction<ZhuoEngineImportFileC, ZhuoEngineImportFileDart>(
            'zhuo_engine_import_file',
          ),
      engineGetStatsJson = lib
          .lookupFunction<ZhuoEngineGetJsonC, ZhuoEngineGetJsonDart>(
            'zhuo_engine_get_stats_json',
          ),
      engineExportUserTsv = lib
          .lookupFunction<ZhuoEngineGetJsonC, ZhuoEngineGetJsonDart>(
            'zhuo_engine_export_user_tsv',
          ),
      engineResetUserDict = lib
          .lookupFunction<ZhuoEngineBoolOpC, ZhuoEngineBoolOpDart>(
            'zhuo_engine_reset_user_dict',
          ),
      engineFlushUserDict = lib
          .lookupFunction<ZhuoEngineBoolOpC, ZhuoEngineBoolOpDart>(
            'zhuo_engine_flush_user_dict',
          ),
      stringFree = lib.lookupFunction<ZhuoStringFreeC, ZhuoStringFreeDart>(
        'zhuo_string_free',
      ),
      sessionNew = lib.lookupFunction<ZhuoSessionNewC, ZhuoSessionNewDart>(
        'zhuo_session_new',
      ),
      sessionFree = lib.lookupFunction<ZhuoSessionFreeC, ZhuoSessionFreeDart>(
        'zhuo_session_free',
      ),
      sessionProcessKey = lib
          .lookupFunction<ZhuoSessionProcessKeyC, ZhuoSessionProcessKeyDart>(
            'zhuo_session_process_key',
          ),
      sessionActivate = lib
          .lookupFunction<ZhuoSessionActivateC, ZhuoSessionActivateDart>(
            'zhuo_session_activate',
          ),
      sessionDeactivate = lib
          .lookupFunction<ZhuoSessionDeactivateC, ZhuoSessionDeactivateDart>(
            'zhuo_session_deactivate',
          ),
      sessionReset = lib
          .lookupFunction<ZhuoSessionResetC, ZhuoSessionResetDart>(
            'zhuo_session_reset',
          ),
      sessionSelectCandidate = lib
          .lookupFunction<ZhuoSessionSelectC, ZhuoSessionSelectDart>(
            'zhuo_session_select_candidate',
          ),
      sessionStepPage = lib
          .lookupFunction<ZhuoSessionStepPageC, ZhuoSessionStepPageDart>(
            'zhuo_session_step_page',
          ),
      sessionToggleInputMode = lib
          .lookupFunction<ZhuoSessionToggleC, ZhuoSessionToggleDart>(
            'zhuo_session_toggle_input_mode',
          ),
      sessionToggleCharset = lib
          .lookupFunction<ZhuoSessionToggleC, ZhuoSessionToggleDart>(
            'zhuo_session_toggle_charset',
          ),
      sessionTogglePunctuation = lib
          .lookupFunction<ZhuoSessionToggleC, ZhuoSessionToggleDart>(
            'zhuo_session_toggle_punctuation',
          ),
      sessionSetT9 = lib
          .lookupFunction<ZhuoSessionSetT9C, ZhuoSessionSetT9Dart>(
            'zhuo_session_set_t9',
          ),
      sessionTotalCandidates = lib
          .lookupFunction<
            ZhuoSessionTotalCandidatesC,
            ZhuoSessionTotalCandidatesDart
          >('zhuo_session_total_candidates'),
      sessionPeekCandidates = lib
          .lookupFunction<
            ZhuoSessionPeekCandidatesC,
            ZhuoSessionPeekCandidatesDart
          >('zhuo_session_peek_candidates'),
      sessionSelectCandidateAt = lib
          .lookupFunction<ZhuoSessionSelectC, ZhuoSessionSelectDart>(
            'zhuo_session_select_candidate_at',
          ),
      sessionSuppressCandidateAt = lib
          .lookupFunction<ZhuoSessionSelectC, ZhuoSessionSelectDart>(
            'zhuo_session_suppress_candidate_at',
          ),
      sessionMoveCaret = lib
          .lookupFunction<ZhuoSessionMoveCaretC, ZhuoSessionMoveCaretDart>(
            'zhuo_session_move_caret',
          ),
      sessionGetT9SyllablesJson = lib
          .lookupFunction<
            ZhuoSessionGetT9SyllablesC,
            ZhuoSessionGetT9SyllablesDart
          >('zhuo_session_get_t9_syllables_json'),
      sessionFilterT9Syllable = lib
          .lookupFunction<
            ZhuoSessionFilterT9SyllableC,
            ZhuoSessionFilterT9SyllableDart
          >('zhuo_session_filter_t9_syllable'),
      engineLoadHandwritingModel = lib
          .lookupFunction<ZhuoEngineSetStrC, ZhuoEngineSetStrDart>(
            'zhuo_engine_load_handwriting_model',
          ),
      engineHasHandwritingModel = lib
          .lookupFunction<ZhuoEngineBoolOpC, ZhuoEngineBoolOpDart>(
            'zhuo_engine_has_handwriting_model',
          ),
      sessionRecognizeHandwriting = lib
          .lookupFunction<
            ZhuoSessionRecognizeHandwritingC,
            ZhuoSessionRecognizeHandwritingDart
          >('zhuo_session_recognize_handwriting'),
      sessionCommitHandwritingCandidate = lib
          .lookupFunction<ZhuoSessionSelectC, ZhuoSessionSelectDart>(
            'zhuo_session_commit_handwriting_candidate',
          ),
      sessionPredictNext = lib
          .lookupFunction<ZhuoSessionPredictNextC, ZhuoSessionPredictNextDart>(
            'zhuo_session_predict_next',
          );

  final ZhuoEngineNewDart engineNew;
  final ZhuoEngineFreeDart engineFree;
  final ZhuoEngineGetJsonDart engineGetConfigJson;
  final ZhuoEngineSetStrDart engineSetConfigJson;
  final ZhuoEngineSetStrDart engineReloadCustomPhrases;
  final ZhuoEngineImportFileDart engineImportFile;
  final ZhuoEngineGetJsonDart engineGetStatsJson;
  final ZhuoEngineGetJsonDart engineExportUserTsv;
  final ZhuoEngineBoolOpDart engineResetUserDict;
  final ZhuoEngineBoolOpDart engineFlushUserDict;
  final ZhuoStringFreeDart stringFree;
  final ZhuoSessionNewDart sessionNew;
  final ZhuoSessionFreeDart sessionFree;
  final ZhuoSessionProcessKeyDart sessionProcessKey;
  final ZhuoSessionActivateDart sessionActivate;
  final ZhuoSessionDeactivateDart sessionDeactivate;
  final ZhuoSessionResetDart sessionReset;
  final ZhuoSessionSelectDart sessionSelectCandidate;
  final ZhuoSessionStepPageDart sessionStepPage;
  final ZhuoSessionToggleDart sessionToggleInputMode;
  final ZhuoSessionToggleDart sessionToggleCharset;
  final ZhuoSessionToggleDart sessionTogglePunctuation;
  final ZhuoSessionSetT9Dart sessionSetT9;
  final ZhuoSessionTotalCandidatesDart sessionTotalCandidates;
  final ZhuoSessionPeekCandidatesDart sessionPeekCandidates;
  final ZhuoSessionSelectDart sessionSelectCandidateAt;
  final ZhuoSessionSelectDart sessionSuppressCandidateAt;
  final ZhuoSessionMoveCaretDart sessionMoveCaret;
  final ZhuoSessionGetT9SyllablesDart sessionGetT9SyllablesJson;
  final ZhuoSessionFilterT9SyllableDart sessionFilterT9Syllable;
  final ZhuoEngineSetStrDart engineLoadHandwritingModel;
  final ZhuoEngineBoolOpDart engineHasHandwritingModel;
  final ZhuoSessionRecognizeHandwritingDart sessionRecognizeHandwriting;
  final ZhuoSessionSelectDart sessionCommitHandwritingCandidate;
  final ZhuoSessionPredictNextDart sessionPredictNext;
}
