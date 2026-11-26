import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../data/ffi/zhuo_ffi_bindings.dart';
import '../../../data/repositories/ime_repository.dart';
import '../../../domain/models/ime_models.dart';
import '../../../domain/models/mobile_config.dart';

/// ViewModel driving the embedded soft keyboard and attached text editor.
class KeyboardViewModel extends ChangeNotifier {
  KeyboardViewModel({required ImeRepository repository})
    : _repository = repository {
    _layoutMode = _repository.config.defaultLayout;
    _repository.addListener(_onRepositoryChanged);
  }

  final ImeRepository _repository;
  TextEditingController? _attachedController;
  VoidCallback? _onHideRequested;

  SoftKeyboardLayout _layoutMode = SoftKeyboardLayout.qwerty;
  SoftKeyboardLayout get layoutMode => _layoutMode;

  KeyboardPanelMode _panelMode = KeyboardPanelMode.letters;
  KeyboardPanelMode get panelMode => _panelMode;

  SymbolCategory _symbolCategory = SymbolCategory.common;
  SymbolCategory get symbolCategory => _symbolCategory;

  ShiftState _shiftState = ShiftState.off;
  ShiftState get shiftState => _shiftState;
  DateTime? _lastShiftTapAt;

  EngineKeyResponse _response = EngineKeyResponse.empty();
  EngineKeyResponse get response => _response;

  List<CandidateItem> _expandedCandidates = const <CandidateItem>[];
  List<CandidateItem> get expandedCandidates => _expandedCandidates;

  List<String> _t9Syllables = const <String>[];
  List<String> get t9Syllables => _t9Syllables;

  String? _activeT9Syllable;
  String? get activeT9Syllable => _activeT9Syllable;

  String? _hudMessage;
  String? get hudMessage => _hudMessage;
  Timer? _hudTimer;

  bool get isReady => _repository.isReady;
  ZhuoMobileConfig get config => _repository.config;
  bool get isComposing => _response.preeditText.isNotEmpty;

  void attachEditor(
    TextEditingController controller, {
    VoidCallback? onHideRequested,
  }) {
    _attachedController = controller;
    _onHideRequested = onHideRequested;
    if (_repository.isReady) {
      _repository.setT9Mode(_layoutMode == SoftKeyboardLayout.t9);
      _response = _repository.activate('com.youdroid.inputmethod.zhuo.sandbox');
      notifyListeners();
    }
  }

  void _onRepositoryChanged() {
    if (_repository.isReady) {
      _repository.setT9Mode(_layoutMode == SoftKeyboardLayout.t9);
    }
    notifyListeners();
  }

  void setLayoutMode(SoftKeyboardLayout next, {bool persistDefault = false}) {
    if (_layoutMode == next && _panelMode == KeyboardPanelMode.letters) return;
    _layoutMode = next;
    _panelMode = KeyboardPanelMode.letters;
    _activeT9Syllable = null;
    _t9Syllables = const <String>[];
    _expandedCandidates = const <CandidateItem>[];
    if (_repository.isReady) {
      _repository.setT9Mode(next == SoftKeyboardLayout.t9);
      _response = EngineKeyResponse.empty(
        isChineseMode: _response.isChineseMode,
        isChinesePunct: !config.isEnglishPunct,
        isTraditional: config.isTraditional,
      );
    }
    if (persistDefault) {
      unawaited(_repository.updateConfig(config.copyWith(defaultLayout: next)));
    }
    notifyListeners();
  }

  void toggleLayoutMode() {
    final next = _layoutMode == SoftKeyboardLayout.qwerty
        ? SoftKeyboardLayout.t9
        : SoftKeyboardLayout.qwerty;
    setLayoutMode(next);
  }

  void openNumericSymbols() {
    _panelMode = _panelMode == KeyboardPanelMode.numericSymbols
        ? KeyboardPanelMode.letters
        : KeyboardPanelMode.numericSymbols;
    notifyListeners();
  }

  void returnToLetters() {
    _panelMode = KeyboardPanelMode.letters;
    notifyListeners();
  }

  void selectSymbolCategory(SymbolCategory category) {
    _symbolCategory = category;
    notifyListeners();
  }

  void toggleExpandedCandidates() {
    if (_panelMode == KeyboardPanelMode.expandedCandidates) {
      _panelMode = KeyboardPanelMode.letters;
    } else {
      _refreshExpandedCandidates();
      _panelMode = KeyboardPanelMode.expandedCandidates;
    }
    notifyListeners();
  }

  void onShiftTap() {
    final now = DateTime.now();
    if (_shiftState == ShiftState.capsLock) {
      _shiftState = ShiftState.off;
      _lastShiftTapAt = null;
    } else if (_shiftState == ShiftState.shifted &&
        _lastShiftTapAt != null &&
        now.difference(_lastShiftTapAt!).inMilliseconds <= 350) {
      _shiftState = ShiftState.capsLock;
      _lastShiftTapAt = null;
    } else if (_shiftState == ShiftState.shifted) {
      _shiftState = ShiftState.off;
      _lastShiftTapAt = now;
    } else {
      _shiftState = ShiftState.shifted;
      _lastShiftTapAt = now;
    }
    _triggerHaptic();
    notifyListeners();
  }

  void onLetterOrDigitTap(String char) {
    _triggerHaptic();
    if (!_repository.isReady) {
      _insertText(char);
      return;
    }

    var effective = char;
    var mods = 0;
    if (_shiftState == ShiftState.capsLock && _isAsciiLetter(char)) {
      effective = char.toUpperCase();
      mods |= ZhuoModMask.capsLock;
    } else if (_shiftState == ShiftState.shifted && _isAsciiLetter(char)) {
      effective = char.toUpperCase();
      mods |= ZhuoModMask.shift;
      _shiftState = ShiftState.off;
    }

    final res = _repository.processChar(effective, modifiers: mods);
    _applyEngineResponse(res, fallbackText: res.consumed ? null : effective);
  }

  void onDirectSymbolTap(String symbol) {
    _triggerHaptic();
    if (!_repository.isReady) {
      _insertText(symbol);
      return;
    }
    if (symbol.length == 1 && isComposing && _response.isChineseMode) {
      final res = _repository.processChar(symbol);
      _applyEngineResponse(res, fallbackText: res.consumed ? null : symbol);
      return;
    }
    if (isComposing) {
      final committed = _repository.selectCandidateInPage(
        _response.highlightedIndex,
      );
      _applyEngineResponse(committed);
    }
    _insertText(symbol);
  }

  void onT9ApostropheTap() {
    _triggerHaptic();
    if (!_repository.isReady) return;
    if (!isComposing) return;
    final res = _repository.processChar("'");
    _applyEngineResponse(res);
  }

  void onT9SyllableTap(String syllable) {
    _triggerHaptic();
    if (!_repository.isReady) return;
    _activeT9Syllable = (_activeT9Syllable == syllable) ? null : syllable;
    final res = _repository.filterT9Syllable(syllable);
    _applyEngineResponse(res, preserveSyllableFilter: true);
  }

  void onBackspaceTap() {
    _triggerHaptic();
    if (!_repository.isReady) {
      _deleteBackwardInEditor();
      return;
    }
    final res = _repository.processMobileKey(ImeRepository.keyBackspace);
    if (!res.consumed) {
      _deleteBackwardInEditor();
    } else {
      _applyEngineResponse(res);
    }
  }

  void onSpaceTap() {
    _triggerHaptic();
    if (!_repository.isReady) {
      _insertText(' ');
      return;
    }
    final res = _repository.processMobileKey(ImeRepository.keySpace);
    _applyEngineResponse(res, fallbackText: res.consumed ? null : ' ');
  }

  void onEnterTap() {
    _triggerHaptic();
    if (!_repository.isReady) {
      _insertText('\n');
      return;
    }
    final res = _repository.processMobileKey(ImeRepository.keyEnter);
    _applyEngineResponse(res, fallbackText: res.consumed ? null : '\n');
  }

  void onClearCompositionTap() {
    _triggerHaptic();
    if (!_repository.isReady) return;
    final res = _repository.processMobileKey(ImeRepository.keyEscape);
    _applyEngineResponse(res);
  }

  void onSpaceSwipeDelta(int steps) {
    if (!_repository.isReady || !isComposing || steps == 0) return;
    final res = _repository.moveCaret(steps);
    _applyEngineResponse(res);
  }

  void onCandidateTap(int indexInPage) {
    _triggerHaptic();
    if (!_repository.isReady) return;
    final res = _repository.selectCandidateInPage(indexInPage);
    _applyEngineResponse(res);
  }

  void onExpandedCandidateTap(int globalIndex) {
    _triggerHaptic();
    if (!_repository.isReady) return;
    final res = _repository.selectCandidateAt(globalIndex);
    _applyEngineResponse(res);
  }

  void onSuppressCandidate(int globalIndex) {
    _triggerHaptic();
    if (!_repository.isReady) return;
    final res = _repository.suppressCandidateAt(globalIndex);
    _applyEngineResponse(res);
  }

  void onStepPage(bool forward) {
    if (!_repository.isReady) return;
    final res = _repository.stepPage(forward);
    _applyEngineResponse(res);
  }

  void onToggleInputMode() {
    _triggerHaptic();
    if (!_repository.isReady) return;
    final res = _repository.toggleInputMode();
    _applyEngineResponse(res);
  }

  Future<void> onToggleCharset() async {
    _triggerHaptic();
    if (!_repository.isReady) return;
    final res = await _repository.toggleCharset();
    _applyEngineResponse(res);
  }

  Future<void> onTogglePunctuation() async {
    _triggerHaptic();
    if (!_repository.isReady) return;
    final res = await _repository.togglePunctuation();
    _applyEngineResponse(res);
  }

  void requestHideKeyboard() {
    _onHideRequested?.call();
  }

  void resetAll() {
    if (_repository.isReady) {
      _repository.resetSession();
    }
    _activeT9Syllable = null;
    _t9Syllables = const <String>[];
    _expandedCandidates = const <CandidateItem>[];
    _panelMode = KeyboardPanelMode.letters;
    _response = EngineKeyResponse.empty(
      isChineseMode: _response.isChineseMode,
      isChinesePunct: !config.isEnglishPunct,
      isTraditional: config.isTraditional,
    );
    notifyListeners();
  }

  void _applyEngineResponse(
    EngineKeyResponse res, {
    String? fallbackText,
    bool preserveSyllableFilter = false,
  }) {
    _response = res;
    if (!preserveSyllableFilter) {
      _activeT9Syllable = null;
    }
    if (res.commitText != null && res.commitText!.isNotEmpty) {
      _insertText(res.commitText!);
    } else if (fallbackText != null && fallbackText.isNotEmpty) {
      _insertText(fallbackText);
    }

    if (res.preeditText.isEmpty) {
      _panelMode = _panelMode == KeyboardPanelMode.expandedCandidates
          ? KeyboardPanelMode.letters
          : _panelMode;
      _expandedCandidates = const <CandidateItem>[];
      _t9Syllables = const <String>[];
      _activeT9Syllable = null;
    } else {
      if (_layoutMode == SoftKeyboardLayout.t9) {
        _t9Syllables = _repository.getT9Syllables();
      }
      if (_panelMode == KeyboardPanelMode.expandedCandidates) {
        _refreshExpandedCandidates();
      }
    }

    if (res.hudBadge != null &&
        res.hudBadge!.isNotEmpty &&
        config.showHudBadge) {
      _showHud(res.hudBadge!);
    }
    notifyListeners();
  }

  void _refreshExpandedCandidates() {
    final total = _repository.totalCandidates();
    if (total <= 0) {
      _expandedCandidates = const <CandidateItem>[];
      return;
    }
    _expandedCandidates = _repository.peekCandidates(offset: 0, limit: 100);
  }

  void _showHud(String message) {
    _hudTimer?.cancel();
    _hudMessage = message;
    _hudTimer = Timer(const Duration(milliseconds: 1100), () {
      _hudMessage = null;
      notifyListeners();
    });
  }

  void _triggerHaptic() {
    if (config.enableHaptics) {
      HapticFeedback.selectionClick();
    }
  }

  bool _isAsciiLetter(String ch) {
    if (ch.length != 1) return false;
    final code = ch.codeUnitAt(0);
    return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
  }

  void _insertText(String text) {
    final controller = _attachedController;
    if (controller == null) return;
    final value = controller.value;
    final currentText = value.text;
    final sel = value.selection;
    final start = sel.isValid
        ? sel.start.clamp(0, currentText.length)
        : currentText.length;
    final end = sel.isValid
        ? sel.end.clamp(0, currentText.length)
        : currentText.length;
    final updated = currentText.replaceRange(start, end, text);
    controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  void _deleteBackwardInEditor() {
    final controller = _attachedController;
    if (controller == null) return;
    final value = controller.value;
    final text = value.text;
    if (text.isEmpty) return;
    final sel = value.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    if (start != end) {
      final updated = text.replaceRange(start, end, '');
      controller.value = TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: start),
      );
      return;
    }
    if (start <= 0) return;
    final prevUnit = text.codeUnitAt(start - 1);
    final deleteFrom = (prevUnit >= 0xDC00 && prevUnit <= 0xDFFF && start >= 2)
        ? start - 2
        : start - 1;
    final updated = text.replaceRange(deleteFrom, start, '');
    controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: deleteFrom),
    );
  }

  @override
  void dispose() {
    _hudTimer?.cancel();
    _repository.removeListener(_onRepositoryChanged);
    super.dispose();
  }
}
