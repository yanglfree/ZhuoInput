import 'dart:async';
import 'dart:io';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import '../../domain/models/ime_models.dart';
import '../../domain/models/mobile_config.dart';
import '../ffi/zhuo_ffi_bindings.dart';
import '../services/engine_ffi_service.dart';
import '../services/local_config_service.dart';
import '../services/platform_ime_service.dart';

/// Single source of truth coordinating the Rust IME engine, config files, and OS IME hosts.
class ImeRepository extends ChangeNotifier {
  ImeRepository({
    EngineFfiService? ffiService,
    LocalConfigService? configService,
    PlatformImeService? platformService,
  }) : _ffi = ffiService ?? EngineFfiService(),
       _configService = configService ?? LocalConfigService(),
       _platform = platformService ?? PlatformImeService();

  final EngineFfiService _ffi;
  final LocalConfigService _configService;
  final PlatformImeService _platform;

  bool _isReady = false;
  bool get isReady => _isReady;

  bool _isFullDictLoaded = false;
  bool get isFullDictLoaded => _isFullDictLoaded;

  bool _hasHandwritingModel = false;
  bool get hasHandwritingModel => _hasHandwritingModel;

  String _userDirPath = '';
  String get userDirPath => _userDirPath;

  String? _initError;
  String? get initError => _initError;

  ZhuoMobileConfig _config = const ZhuoMobileConfig();
  ZhuoMobileConfig get config => _config;

  DictionaryStats _stats = const DictionaryStats();
  DictionaryStats get stats => _stats;

  Timer? _statsDebounceTimer;

  List<CustomPhraseEntry> _customPhrases = const <CustomPhraseEntry>[];
  List<CustomPhraseEntry> get customPhrases => _customPhrases;

  ImeSystemStatus _systemStatus = const ImeSystemStatus(
    platformName: 'mobile',
    isEnabledInSystem: false,
    isSelectedAsDefault: false,
    supportsDirectImePicker: false,
    statusSummary: '正在检查系统输入法状态...',
  );
  ImeSystemStatus get systemStatus => _systemStatus;

  Future<void> initialize() async {
    if (_isReady) return;
    try {
      final paths = await _platform.getSharedPaths();
      _userDirPath = paths.userDirPath;

      _config = await _configService.loadConfig(_userDirPath);
      _customPhrases = await _configService.loadCustomPhrases(_userDirPath);

      var dictToOpen = paths.systemDictPath;
      var fullDict = File(dictToOpen).existsSync();
      if (!fullDict && File(paths.seedDictPath).existsSync()) {
        dictToOpen = paths.seedDictPath;
      }

      if (dictToOpen.isNotEmpty && File(dictToOpen).existsSync()) {
        final ok = _ffi.init(
          systemDictPath: dictToOpen,
          userDataDir: _userDirPath,
        );
        if (ok) {
          _isReady = true;
          _isFullDictLoaded = fullDict;
          _loadHandwritingIfPresent(paths.handwritingModelPath, dictToOpen);
          _syncConfigAndPhrasesToEngine();
          _stats = _ffi.getStats();
        } else {
          _initError = '词库加载失败: $dictToOpen';
        }
      } else {
        _initError = '未找到词库文件';
      }

      unawaited(refreshSystemStatus());
      notifyListeners();

      if (paths.needsExtract) {
        final extractedPath = await _platform.ensureSystemDictExtracted();
        if (extractedPath != null &&
            extractedPath.isNotEmpty &&
            File(extractedPath).existsSync() &&
            (!_isReady || !_isFullDictLoaded)) {
          final ok = _ffi.init(
            systemDictPath: extractedPath,
            userDataDir: _userDirPath,
          );
          if (ok) {
            _isReady = true;
            _isFullDictLoaded = true;
            _initError = null;
            _loadHandwritingIfPresent(
              paths.handwritingModelPath,
              extractedPath,
            );
            _syncConfigAndPhrasesToEngine();
            _stats = _ffi.getStats();
            await _platform.notifyConfigUpdated();
            notifyListeners();
          }
        }
      }
    } catch (e) {
      _initError = e.toString();
      notifyListeners();
    }
  }

  /// Direct deterministic initialization for FFI unit/widget tests.
  Future<bool> initializeWithPaths({
    required String systemDictPath,
    required String userDirPath,
    String? handwritingModelPath,
  }) async {
    _userDirPath = userDirPath;
    _config = await _configService.loadConfig(_userDirPath);
    _customPhrases = await _configService.loadCustomPhrases(_userDirPath);

    final ok = _ffi.init(
      systemDictPath: systemDictPath,
      userDataDir: _userDirPath,
    );
    _isReady = ok;
    _isFullDictLoaded = ok;
    if (ok) {
      _initError = null;
      _loadHandwritingIfPresent(handwritingModelPath ?? '', systemDictPath);
      _syncConfigAndPhrasesToEngine();
      _stats = _ffi.getStats();
    }
    notifyListeners();
    return ok;
  }

  void _loadHandwritingIfPresent(String explicitPath, String dictPath) {
    if (_ffi.hasHandwritingModel()) {
      _hasHandwritingModel = true;
      return;
    }
    final candidates = <String>[
      if (explicitPath.isNotEmpty) explicitPath,
      if (dictPath.isNotEmpty)
        '${File(dictPath).parent.path}/handwriting.zhand',
      if (_userDirPath.isNotEmpty) '$_userDirPath/handwriting.zhand',
    ];
    for (final path in candidates) {
      if (path.isNotEmpty && File(path).existsSync()) {
        if (_ffi.loadHandwritingModel(path)) {
          _hasHandwritingModel = true;
          return;
        }
      }
    }
    _hasHandwritingModel = _ffi.hasHandwritingModel();
  }

  void _syncConfigAndPhrasesToEngine() {
    if (!_isReady) return;
    _ffi.applyConfigJson(_config.toJsonString());
    _ffi.reloadCustomPhrases(
      _configService.serializePhrasesTsv(_customPhrases),
    );
  }

  Future<void> refreshSystemStatus() async {
    _systemStatus = await _platform.getImeStatus();
    notifyListeners();
  }

  Future<bool> openSystemImeSettings() async {
    final ok = await _platform.openImeSettings();
    await refreshSystemStatus();
    return ok;
  }

  Future<bool> showSystemImePicker() async {
    final ok = await _platform.showImePicker();
    await refreshSystemStatus();
    return ok;
  }

  Future<void> updateConfig(ZhuoMobileConfig next) async {
    _config = next;
    if (_userDirPath.isNotEmpty) {
      await _configService.saveConfig(_userDirPath, next);
    }
    if (_isReady) {
      _ffi.applyConfigJson(next.toJsonString());
    }
    await _platform.notifyConfigUpdated();
    notifyListeners();
  }

  Future<void> addCustomPhrase(String code, String text, {int rank = 1}) async {
    final c = code.trim().toLowerCase();
    final t = text.trim();
    if (c.isEmpty || t.isEmpty) return;
    final next = <CustomPhraseEntry>[
      ..._customPhrases,
      CustomPhraseEntry(code: c, text: t, rank: rank),
    ];
    await _savePhrases(next);
  }

  Future<void> removeCustomPhraseAt(int index) async {
    if (index < 0 || index >= _customPhrases.length) return;
    final next = List<CustomPhraseEntry>.from(_customPhrases)..removeAt(index);
    await _savePhrases(next);
  }

  Future<void> _savePhrases(List<CustomPhraseEntry> next) async {
    _customPhrases = next;
    if (_userDirPath.isNotEmpty) {
      await _configService.saveCustomPhrases(_userDirPath, next);
    }
    if (_isReady) {
      _ffi.reloadCustomPhrases(_configService.serializePhrasesTsv(next));
      _stats = _ffi.getStats();
    }
    await _platform.notifyConfigUpdated();
    notifyListeners();
  }

  Future<String> pickAndImportLexicon() async {
    if (!_isReady) return '引擎未就绪';
    final path = await _platform.pickImportFile();
    if (path == null || path.isEmpty) return '已取消选择';
    return importLexiconPath(path);
  }

  Future<String> importLexiconPath(String path) async {
    if (!_isReady) return '引擎未就绪';
    final result = _ffi.importLexiconFile(path);
    refreshStats();
    await _platform.notifyConfigUpdated();
    if (result['ok'] == true) {
      final title =
          (result['title'] as String?) ?? File(path).uri.pathSegments.last;
      final count = (result['importedCount'] as num?)?.toInt() ?? 0;
      return '已导入《$title》共 $count 条词条';
    }
    return '导入失败：${result['error'] ?? '未知格式'}';
  }

  Future<bool> exportUserLexicon() async {
    if (!_isReady) return false;
    final tsv = _ffi.exportUserTsv();
    if (tsv == null) return false;
    return _platform.exportTextFile(
      fileName: 'zhuo_user_lexicon.tsv',
      content: tsv,
    );
  }

  Future<bool> resetUserLexicon() async {
    if (!_isReady) return false;
    final ok = _ffi.resetUserDict();
    refreshStats();
    await _platform.notifyConfigUpdated();
    return ok;
  }

  static bool _statsEqual(DictionaryStats a, DictionaryStats b) {
    return a.systemEntries == b.systemEntries &&
        a.systemBigrams == b.systemBigrams &&
        a.userWords == b.userWords &&
        a.userCommits == b.userCommits &&
        a.userBigrams == b.userBigrams &&
        a.suppressedWords == b.suppressedWords &&
        a.customPhrases == b.customPhrases;
  }

  void _scheduleRefreshStats() {
    if (!_isReady) return;
    _statsDebounceTimer?.cancel();
    _statsDebounceTimer = Timer(const Duration(milliseconds: 450), () {
      _statsDebounceTimer = null;
      refreshStats();
    });
  }

  void refreshStats() {
    if (!_isReady) return;
    final next = _ffi.getStats();
    if (_statsEqual(_stats, next)) return;
    _stats = next;
    notifyListeners();
  }

  // --- Direct Session Operations for Built-in Soft Keyboard ---

  EngineKeyResponse activate(String appId) => _ffi.activate(appId);

  void setT9Mode(bool enabled) => _ffi.setT9Mode(enabled);

  void resetSession() => _ffi.resetSession();

  EngineKeyResponse processChar(String ch, {int modifiers = 0}) {
    final res = _ffi.processChar(ch, modifiers: modifiers);
    if (res.commitText != null) _scheduleRefreshStats();
    return res;
  }

  EngineKeyResponse processMobileKey(int keycode, {int modifiers = 0}) {
    final res = _ffi.processMobileKey(
      rawKeycode: keycode,
      modifiers: modifiers,
    );
    if (res.commitText != null) _scheduleRefreshStats();
    return res;
  }

  EngineKeyResponse selectCandidateInPage(int indexInPage) {
    final res = _ffi.selectCandidateInPage(indexInPage);
    if (res.commitText != null) _scheduleRefreshStats();
    return res;
  }

  EngineKeyResponse selectCandidateAt(int globalIndex) {
    final res = _ffi.selectCandidateAt(globalIndex);
    if (res.commitText != null) _scheduleRefreshStats();
    return res;
  }

  EngineKeyResponse suppressCandidateAt(int globalIndex) {
    final res = _ffi.suppressCandidateAt(globalIndex);
    refreshStats();
    return res;
  }

  EngineKeyResponse stepPage(bool forward) => _ffi.stepPage(forward);

  EngineKeyResponse toggleInputMode() => _ffi.toggleInputMode();

  Future<EngineKeyResponse> toggleCharset() async {
    final res = _ffi.toggleCharset();
    final nextCharset = res.isTraditional ? 'traditional' : 'simplified';
    if (nextCharset != _config.charset) {
      await updateConfig(_config.copyWith(charset: nextCharset));
    }
    return res;
  }

  Future<EngineKeyResponse> togglePunctuation() async {
    final res = _ffi.togglePunctuation();
    final nextPunct = res.isChinesePunct ? 'chinese' : 'english';
    if (nextPunct != _config.punctuationMode) {
      await updateConfig(_config.copyWith(punctuationMode: nextPunct));
    }
    return res;
  }

  EngineKeyResponse moveCaret(int delta, {bool bySyllable = false}) =>
      _ffi.moveCaret(delta, bySyllable: bySyllable);

  int totalCandidates() => _ffi.totalCandidates();

  List<CandidateItem> peekCandidates({int offset = 0, int limit = 256}) =>
      _ffi.peekCandidates(offset: offset, limit: limit);

  List<String> getT9Syllables() => _ffi.getT9Syllables();

  EngineKeyResponse filterT9Syllable(String? syllable) =>
      _ffi.filterT9Syllable(syllable);

  EngineKeyResponse recognizeHandwriting(List<List<Offset>> strokes) =>
      _ffi.recognizeHandwriting(strokes);

  EngineKeyResponse commitHandwritingCandidate(int globalIndex) {
    final res = _ffi.commitHandwritingCandidate(globalIndex);
    if (res.commitText != null) _scheduleRefreshStats();
    return res;
  }

  EngineKeyResponse predictNext(String contextText) =>
      _ffi.predictNext(contextText);

  /// Exposes mobile keycodes for clean caller usage.
  static int get keyBackspace => ZhuoMobileKeyCode.backspace;
  static int get keyEnter => ZhuoMobileKeyCode.enter;
  static int get keySpace => ZhuoMobileKeyCode.space;
  static int get keyEscape => ZhuoMobileKeyCode.escape;

  @override
  void dispose() {
    _statsDebounceTimer?.cancel();
    _statsDebounceTimer = null;
    _ffi.flushUserDict();
    _ffi.dispose();
    super.dispose();
  }
}
