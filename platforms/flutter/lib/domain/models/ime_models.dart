/// Soft keyboard primary layout modes.
enum SoftKeyboardLayout {
  qwerty('qwerty', '26键全键'),
  t9('t9', '9键九宫格'),
  handwriting('handwriting', '手写');

  const SoftKeyboardLayout(this.wireValue, this.displayName);
  final String wireValue;
  final String displayName;

  static SoftKeyboardLayout fromWire(String? value) {
    for (final item in values) {
      if (item.wireValue == value) {
        return item;
      }
    }
    return SoftKeyboardLayout.qwerty;
  }
}

/// Active sub-panel inside the soft keyboard.
enum KeyboardPanelMode {
  letters,
  numericSymbols,
  expandedCandidates,
  quickMenu,
  emoji,
  layoutPicker,
  voice,
}

/// Shift key state for 26-key QWERTY.
enum ShiftState { off, shifted, capsLock }

/// Symbol categories inside [KeyboardPanelMode.numericSymbols].
enum SymbolCategory {
  common('常用'),
  chinese('中文'),
  english('英文'),
  math('数学');

  const SymbolCategory(this.label);
  final String label;
}

class CandidateItem {
  const CandidateItem({
    required this.index,
    required this.text,
    this.comment = '',
  });

  final int index;
  final String text;
  final String comment;
}

class EngineKeyResponse {
  const EngineKeyResponse({
    required this.consumed,
    required this.commitText,
    required this.preeditText,
    required this.preeditCaretUtf16,
    required this.candidates,
    required this.highlightedIndex,
    required this.pageIndex,
    required this.totalPages,
    required this.hasPrevPage,
    required this.hasNextPage,
    required this.isChineseMode,
    required this.isChinesePunct,
    required this.isTraditional,
    this.hudBadge,
  });

  factory EngineKeyResponse.empty({
    bool isChineseMode = true,
    bool isChinesePunct = true,
    bool isTraditional = false,
  }) {
    return EngineKeyResponse(
      consumed: false,
      commitText: null,
      preeditText: '',
      preeditCaretUtf16: 0,
      candidates: const <CandidateItem>[],
      highlightedIndex: 0,
      pageIndex: 0,
      totalPages: 0,
      hasPrevPage: false,
      hasNextPage: false,
      isChineseMode: isChineseMode,
      isChinesePunct: isChinesePunct,
      isTraditional: isTraditional,
      hudBadge: null,
    );
  }

  final bool consumed;
  final String? commitText;
  final String preeditText;
  final int preeditCaretUtf16;
  final List<CandidateItem> candidates;
  final int highlightedIndex;
  final int pageIndex;
  final int totalPages;
  final bool hasPrevPage;
  final bool hasNextPage;
  final bool isChineseMode;
  final bool isChinesePunct;
  final bool isTraditional;
  final String? hudBadge;
}

class DictionaryStats {
  const DictionaryStats({
    this.systemEntries = 0,
    this.systemBigrams = 0,
    this.userWords = 0,
    this.userCommits = 0,
    this.userBigrams = 0,
    this.suppressedWords = 0,
    this.customPhrases = 0,
  });

  factory DictionaryStats.fromJson(Map<String, dynamic> json) {
    int readInt(String key) => (json[key] as num?)?.toInt() ?? 0;
    return DictionaryStats(
      systemEntries: readInt('systemEntries'),
      systemBigrams: readInt('systemBigrams'),
      userWords: readInt('userWords'),
      userCommits: readInt('userCommits'),
      userBigrams: readInt('userBigrams'),
      suppressedWords: readInt('suppressedWords'),
      customPhrases: readInt('customPhrases'),
    );
  }

  final int systemEntries;
  final int systemBigrams;
  final int userWords;
  final int userCommits;
  final int userBigrams;
  final int suppressedWords;
  final int customPhrases;
}

class CustomPhraseEntry {
  const CustomPhraseEntry({
    required this.code,
    required this.text,
    this.rank = 1,
  });

  final String code;
  final String text;
  final int rank;

  CustomPhraseEntry copyWith({String? code, String? text, int? rank}) {
    return CustomPhraseEntry(
      code: code ?? this.code,
      text: text ?? this.text,
      rank: rank ?? this.rank,
    );
  }
}

class ImeSystemStatus {
  const ImeSystemStatus({
    required this.platformName,
    required this.isEnabledInSystem,
    required this.isSelectedAsDefault,
    required this.supportsDirectImePicker,
    required this.statusSummary,
  });

  final String platformName;
  final bool isEnabledInSystem;
  final bool isSelectedAsDefault;
  final bool supportsDirectImePicker;
  final String statusSummary;
}

class SharedDictPaths {
  const SharedDictPaths({
    required this.userDirPath,
    required this.systemDictPath,
    required this.seedDictPath,
    required this.needsExtract,
    this.handwritingModelPath = '',
  });

  final String userDirPath;
  final String systemDictPath;
  final String seedDictPath;
  final bool needsExtract;
  final String handwritingModelPath;
}
