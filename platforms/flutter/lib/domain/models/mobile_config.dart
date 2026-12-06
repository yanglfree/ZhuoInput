import 'dart:convert';

import 'ime_models.dart';

/// Pinyin input schemas matching `PinyinSchema` in `zhuo-pinyin`.
enum PinyinSchemaOption {
  fullPinyin('full_pinyin', '全拼'),
  xiaohe('xiaohe', '小鹤双拼'),
  ziranma('ziranma', '自然码双拼'),
  sogou('sogou', '搜狗双拼'),
  microsoft('microsoft', '微软双拼'),
  zhinengAbc('zhineng_abc', '智能ABC双拼');

  const PinyinSchemaOption(this.wireValue, this.displayName);
  final String wireValue;
  final String displayName;

  bool get isShuangpin => this != PinyinSchemaOption.fullPinyin;

  static PinyinSchemaOption fromWire(String? value) {
    for (final item in values) {
      if (item.wireValue == value) {
        return item;
      }
    }
    return PinyinSchemaOption.fullPinyin;
  }

  /// Concise keycap hint shown beneath QWERTY keys when a Shuangpin schema is active.
  Map<String, String> get shuangpinKeyHints {
    switch (this) {
      case PinyinSchemaOption.fullPinyin:
        return const <String, String>{};
      case PinyinSchemaOption.xiaohe:
        return const <String, String>{
          'q': 'iu',
          'w': 'ei',
          'e': 'e',
          'r': 'uan',
          't': 'ue',
          'y': 'un',
          'u': 'sh/u',
          'i': 'ch/i',
          'o': 'uo',
          'p': 'ie',
          'a': 'a',
          's': 'ong',
          'd': 'ai',
          'f': 'en',
          'g': 'eng',
          'h': 'ang',
          'j': 'an',
          'k': 'ing',
          'l': 'iang',
          'z': 'ou',
          'x': 'ia/ua',
          'c': 'ao',
          'v': 'zh/ui',
          'b': 'in',
          'n': 'iao',
          'm': 'ian',
        };
      case PinyinSchemaOption.ziranma:
        return const <String, String>{
          'q': 'iu',
          'w': 'ia/ua',
          'e': 'e',
          'r': 'uan',
          't': 'ue',
          'y': 'uai',
          'u': 'sh/u',
          'i': 'ch/i',
          'o': 'uo',
          'p': 'un',
          'a': 'a',
          's': 'ong',
          'd': 'iang',
          'f': 'en',
          'g': 'eng',
          'h': 'ang',
          'j': 'an',
          'k': 'ao',
          'l': 'ai',
          'z': 'ei',
          'x': 'ie',
          'c': 'iao',
          'v': 'zh/ui',
          'b': 'ou',
          'n': 'in',
          'm': 'ian',
        };
      case PinyinSchemaOption.sogou:
        return const <String, String>{
          'q': 'iu',
          'w': 'ia/ua',
          'e': 'e',
          'r': 'uan',
          't': 'ue',
          'y': 'uai',
          'u': 'sh/u',
          'i': 'ch/i',
          'o': 'uo',
          'p': 'un',
          'a': 'a',
          's': 'ong',
          'd': 'iang',
          'f': 'en',
          'g': 'eng',
          'h': 'ang',
          'j': 'an',
          'k': 'ao',
          'l': 'ai',
          'z': 'ei',
          'x': 'ie',
          'c': 'iao',
          'v': 'zh/ui',
          'b': 'ou',
          'n': 'in',
          'm': 'ian',
        };
      case PinyinSchemaOption.microsoft:
        return const <String, String>{
          'q': 'iu',
          'w': 'ia/ua',
          'e': 'e',
          'r': 'uan',
          't': 'ue',
          'y': 'uai',
          'u': 'sh/u',
          'i': 'ch/i',
          'o': 'uo',
          'p': 'un',
          'a': 'a',
          's': 'ong',
          'd': 'iang',
          'f': 'en',
          'g': 'eng',
          'h': 'ang',
          'j': 'an',
          'k': 'ao',
          'l': 'ai',
          'z': 'ei',
          'x': 'ie',
          'c': 'iao',
          'v': 'zh/ui',
          'b': 'ou',
          'n': 'in',
          'm': 'ian',
        };
      case PinyinSchemaOption.zhinengAbc:
        return const <String, String>{
          'q': 'ei',
          'w': 'ian',
          'e': 'ch/e',
          'r': 'iu',
          't': 'iang',
          'y': 'ing',
          'u': 'u',
          'i': 'i',
          'o': 'o/uo',
          'p': 'uan',
          'a': 'zh/a',
          's': 'ong',
          'd': 'ia/ua',
          'f': 'en',
          'g': 'eng',
          'h': 'ang',
          'j': 'an',
          'k': 'ao',
          'l': 'ai',
          'z': 'iao',
          'x': 'ie',
          'c': 'in/un',
          'v': 'sh/v',
          'b': 'ou',
          'n': 'ue',
          'm': 'ui',
        };
    }
  }
}

/// 12 fuzzy Pinyin pairs matching bit positions in `FuzzyFlags` (`fuzzy.rs`).
class FuzzyPairOption {
  const FuzzyPairOption(this.label, this.bit);
  final String label;
  final int bit;

  int get mask => 1 << bit;

  static const List<FuzzyPairOption> all = <FuzzyPairOption>[
    FuzzyPairOption('z = zh', 0),
    FuzzyPairOption('c = ch', 1),
    FuzzyPairOption('s = sh', 2),
    FuzzyPairOption('n = l', 3),
    FuzzyPairOption('f = h', 4),
    FuzzyPairOption('r = l', 5),
    FuzzyPairOption('k = g', 6),
    FuzzyPairOption('an = ang', 7),
    FuzzyPairOption('en = eng', 8),
    FuzzyPairOption('in = ing', 9),
    FuzzyPairOption('ian = iang', 10),
    FuzzyPairOption('uan = uang', 11),
  ];
}

enum CandidateThemePreset {
  systemVibrancy('system_vibrancy', '系统质感'),
  sogouBlue('sogou_blue', '经典蓝白'),
  inkDark('ink_dark', '深邃墨黑'),
  warmPaper('warm_paper', '暖白护眼');

  const CandidateThemePreset(this.wireValue, this.displayName);
  final String wireValue;
  final String displayName;

  static CandidateThemePreset fromWire(String? value) {
    for (final item in values) {
      if (item.wireValue == value) {
        return item;
      }
    }
    return CandidateThemePreset.systemVibrancy;
  }
}

enum HandwritingInkColor {
  theme('theme', '跟随主题'),
  ink('ink', '墨黑/纯白'),
  blue('blue', '搜狗蓝'),
  crimson('crimson', '朱砂红');

  const HandwritingInkColor(this.wireValue, this.displayName);
  final String wireValue;
  final String displayName;

  static HandwritingInkColor fromWire(String? value) {
    for (final item in values) {
      if (item.wireValue == value) {
        return item;
      }
    }
    return HandwritingInkColor.theme;
  }
}

/// Unified mobile configuration persisted to `config.json`.
///
/// The top-level engine keys match `EngineConfig` in `crates/zhuo-core/src/config.rs`
/// so Rust's `zhuo_engine_set_config_json` reads it directly without translation loss,
/// while mobile-only keys use `#[serde(default)]`-safe extra fields ignored by Rust.
class ZhuoMobileConfig {
  const ZhuoMobileConfig({
    this.pinyinSchema = PinyinSchemaOption.fullPinyin,
    this.fuzzyFlags = 0,
    this.charset = 'simplified',
    this.punctuationMode = 'chinese',
    this.smartNumericPunct = true,
    this.pageSize = 7,
    this.shiftToggleAction = 'commit_raw_ascii',
    this.arrowKeysMode = 'candidate_highlight',
    this.autoEnglishCamelcase = true,
    this.enableEnglishCandidates = true,
    this.enableVMode = true,
    this.enableMacros = true,
    this.enableAbbrevPinyin = true,
    this.enableTypoCorrection = true,
    this.defaultLayout = SoftKeyboardLayout.qwerty,
    this.candidateTheme = CandidateThemePreset.systemVibrancy,
    this.keyboardHeightScale = 1.0,
    this.enableHaptics = true,
    this.enableKeyPopup = true,
    this.showHudBadge = true,
    this.handwritingStrokeWidth = 5.0,
    this.handwritingAutoCommitMs = 950,
    this.handwritingShowPinyin = true,
    this.handwritingInkColor = HandwritingInkColor.theme,
  });

  factory ZhuoMobileConfig.fromJson(Map<String, dynamic> json) {
    return ZhuoMobileConfig(
      pinyinSchema: PinyinSchemaOption.fromWire(
        json['pinyin_schema'] as String?,
      ),
      fuzzyFlags: (json['fuzzy_flags'] as num?)?.toInt() ?? 0,
      charset: (json['charset'] as String?) ?? 'simplified',
      punctuationMode: (json['punctuation_mode'] as String?) ?? 'chinese',
      smartNumericPunct: (json['smart_numeric_punct'] as bool?) ?? true,
      pageSize: ((json['page_size'] as num?)?.toInt() ?? 7).clamp(5, 9),
      shiftToggleAction:
          (json['shift_toggle_action'] as String?) ?? 'commit_raw_ascii',
      arrowKeysMode:
          (json['arrow_keys_mode'] as String?) ?? 'candidate_highlight',
      autoEnglishCamelcase: (json['auto_english_camelcase'] as bool?) ?? true,
      enableEnglishCandidates:
          (json['enable_english_candidates'] as bool?) ?? true,
      enableVMode: (json['enable_v_mode'] as bool?) ?? true,
      enableMacros: (json['enable_macros'] as bool?) ?? true,
      enableAbbrevPinyin: (json['enable_abbrev_pinyin'] as bool?) ?? true,
      enableTypoCorrection: (json['enable_typo_correction'] as bool?) ?? true,
      defaultLayout: SoftKeyboardLayout.fromWire(
        json['default_layout'] as String?,
      ),
      candidateTheme: CandidateThemePreset.fromWire(
        json['candidate_theme'] as String?,
      ),
      keyboardHeightScale:
          ((json['keyboard_height_scale'] as num?)?.toDouble() ?? 1.0).clamp(
            0.85,
            1.25,
          ),
      enableHaptics: (json['enable_haptics'] as bool?) ?? true,
      enableKeyPopup: (json['enable_key_popup'] as bool?) ?? true,
      showHudBadge: (json['show_hud_badge'] as bool?) ?? true,
      handwritingStrokeWidth:
          ((json['handwriting_stroke_width'] as num?)?.toDouble() ?? 5.0).clamp(
            3.0,
            9.0,
          ),
      handwritingAutoCommitMs:
          ((json['handwriting_auto_commit_ms'] as num?)?.toInt() ?? 950).clamp(
            0,
            2000,
          ),
      handwritingShowPinyin: (json['handwriting_show_pinyin'] as bool?) ?? true,
      handwritingInkColor: HandwritingInkColor.fromWire(
        json['handwriting_ink_color'] as String?,
      ),
    );
  }

  final PinyinSchemaOption pinyinSchema;
  final int fuzzyFlags;
  final String charset;
  final String punctuationMode;
  final bool smartNumericPunct;
  final int pageSize;
  final String shiftToggleAction;
  final String arrowKeysMode;
  final bool autoEnglishCamelcase;
  final bool enableEnglishCandidates;
  final bool enableVMode;
  final bool enableMacros;
  final bool enableAbbrevPinyin;
  final bool enableTypoCorrection;
  final SoftKeyboardLayout defaultLayout;
  final CandidateThemePreset candidateTheme;
  final double keyboardHeightScale;
  final bool enableHaptics;
  final bool enableKeyPopup;
  final bool showHudBadge;
  final double handwritingStrokeWidth;
  final int handwritingAutoCommitMs;
  final bool handwritingShowPinyin;
  final HandwritingInkColor handwritingInkColor;

  bool get isTraditional => charset == 'traditional';
  bool get isEnglishPunct => punctuationMode == 'english';

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'pinyin_schema': pinyinSchema.wireValue,
      'fuzzy_flags': fuzzyFlags,
      'charset': charset,
      'punctuation_mode': punctuationMode,
      'smart_numeric_punct': smartNumericPunct,
      'page_size': pageSize,
      'shift_toggle_action': shiftToggleAction,
      'arrow_keys_mode': arrowKeysMode,
      'auto_english_camelcase': autoEnglishCamelcase,
      'enable_english_candidates': enableEnglishCandidates,
      'enable_v_mode': enableVMode,
      'enable_macros': enableMacros,
      'enable_abbrev_pinyin': enableAbbrevPinyin,
      'enable_typo_correction': enableTypoCorrection,
      'default_layout': defaultLayout.wireValue,
      'candidate_theme': candidateTheme.wireValue,
      'keyboard_height_scale': keyboardHeightScale,
      'enable_haptics': enableHaptics,
      'enable_key_popup': enableKeyPopup,
      'show_hud_badge': showHudBadge,
      'handwriting_stroke_width': handwritingStrokeWidth,
      'handwriting_auto_commit_ms': handwritingAutoCommitMs,
      'handwriting_show_pinyin': handwritingShowPinyin,
      'handwriting_ink_color': handwritingInkColor.wireValue,
    };
  }

  String toJsonString() => jsonEncode(toJson());

  ZhuoMobileConfig copyWith({
    PinyinSchemaOption? pinyinSchema,
    int? fuzzyFlags,
    String? charset,
    String? punctuationMode,
    bool? smartNumericPunct,
    int? pageSize,
    String? shiftToggleAction,
    String? arrowKeysMode,
    bool? autoEnglishCamelcase,
    bool? enableEnglishCandidates,
    bool? enableVMode,
    bool? enableMacros,
    bool? enableAbbrevPinyin,
    bool? enableTypoCorrection,
    SoftKeyboardLayout? defaultLayout,
    CandidateThemePreset? candidateTheme,
    double? keyboardHeightScale,
    bool? enableHaptics,
    bool? enableKeyPopup,
    bool? showHudBadge,
    double? handwritingStrokeWidth,
    int? handwritingAutoCommitMs,
    bool? handwritingShowPinyin,
    HandwritingInkColor? handwritingInkColor,
  }) {
    return ZhuoMobileConfig(
      pinyinSchema: pinyinSchema ?? this.pinyinSchema,
      fuzzyFlags: fuzzyFlags ?? this.fuzzyFlags,
      charset: charset ?? this.charset,
      punctuationMode: punctuationMode ?? this.punctuationMode,
      smartNumericPunct: smartNumericPunct ?? this.smartNumericPunct,
      pageSize: pageSize ?? this.pageSize,
      shiftToggleAction: shiftToggleAction ?? this.shiftToggleAction,
      arrowKeysMode: arrowKeysMode ?? this.arrowKeysMode,
      autoEnglishCamelcase: autoEnglishCamelcase ?? this.autoEnglishCamelcase,
      enableEnglishCandidates:
          enableEnglishCandidates ?? this.enableEnglishCandidates,
      enableVMode: enableVMode ?? this.enableVMode,
      enableMacros: enableMacros ?? this.enableMacros,
      enableAbbrevPinyin: enableAbbrevPinyin ?? this.enableAbbrevPinyin,
      enableTypoCorrection: enableTypoCorrection ?? this.enableTypoCorrection,
      defaultLayout: defaultLayout ?? this.defaultLayout,
      candidateTheme: candidateTheme ?? this.candidateTheme,
      keyboardHeightScale: keyboardHeightScale ?? this.keyboardHeightScale,
      enableHaptics: enableHaptics ?? this.enableHaptics,
      enableKeyPopup: enableKeyPopup ?? this.enableKeyPopup,
      showHudBadge: showHudBadge ?? this.showHudBadge,
      handwritingStrokeWidth:
          handwritingStrokeWidth ?? this.handwritingStrokeWidth,
      handwritingAutoCommitMs:
          handwritingAutoCommitMs ?? this.handwritingAutoCommitMs,
      handwritingShowPinyin:
          handwritingShowPinyin ?? this.handwritingShowPinyin,
      handwritingInkColor: handwritingInkColor ?? this.handwritingInkColor,
    );
  }
}
