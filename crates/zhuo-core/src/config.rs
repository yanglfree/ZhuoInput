use crate::decoder::DecoderTuning;
use serde::{Deserialize, Serialize};
use zhuo_pinyin::{FuzzyFlags, PinyinSchema};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum InputMode {
    #[default]
    Chinese,
    Ascii,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum CharsetMode {
    #[default]
    Simplified,
    Traditional,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum PunctuationMode {
    #[default]
    Chinese,
    English,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum ShiftToggleAction {
    #[default]
    CommitRawAscii,
    CommitCandidate,
    DiscardPreedit,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum ArrowKeysMode {
    #[default]
    CandidateHighlight,
    PreeditCaret,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum CandidateOrientation {
    #[default]
    Horizontal,
    Vertical,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum CandidateTheme {
    #[default]
    SystemVibrancy,
    SogouBlue,
    InkDark,
    WarmPaper,
}

mod fuzzy_bits {
    use serde::{Deserialize, Deserializer, Serializer};
    use zhuo_pinyin::FuzzyFlags;

    pub fn serialize<S: Serializer>(flags: &FuzzyFlags, s: S) -> Result<S::Ok, S::Error> {
        s.serialize_u32(flags.bits())
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<FuzzyFlags, D::Error> {
        let bits = u32::deserialize(d)?;
        Ok(FuzzyFlags::from_bits_truncate(bits))
    }
}

#[inline]
fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct EngineConfig {
    pub pinyin_schema: PinyinSchema,
    #[serde(with = "fuzzy_bits")]
    pub fuzzy_flags: FuzzyFlags,
    pub charset: CharsetMode,
    pub punctuation_mode: PunctuationMode,
    pub smart_numeric_punct: bool,
    pub page_size: usize,
    pub shift_toggle_action: ShiftToggleAction,
    pub arrow_keys_mode: ArrowKeysMode,
    pub auto_english_camelcase: bool,
    /// Offer the typed ASCII word as a candidate and remember it (`windows` -> `wind` recalls it).
    pub enable_english_candidates: bool,
    pub enable_v_mode: bool,
    pub enable_macros: bool,
    pub enable_abbrev_pinyin: bool,
    pub enable_typo_correction: bool,
    #[serde(default = "default_true")]
    pub handwriting_show_pinyin: bool,
    pub ascii_default_apps: Vec<String>,
    /// Internal decoder tuning constants; intentionally skipped from user config JSON and UI.
    #[serde(skip)]
    pub tuning: DecoderTuning,
}

impl Default for EngineConfig {
    fn default() -> Self {
        Self {
            pinyin_schema: PinyinSchema::FullPinyin,
            fuzzy_flags: FuzzyFlags::empty(),
            charset: CharsetMode::Simplified,
            punctuation_mode: PunctuationMode::Chinese,
            smart_numeric_punct: true,
            page_size: 7,
            shift_toggle_action: ShiftToggleAction::CommitRawAscii,
            arrow_keys_mode: ArrowKeysMode::CandidateHighlight,
            auto_english_camelcase: true,
            enable_english_candidates: true,
            enable_v_mode: true,
            enable_macros: true,
            enable_abbrev_pinyin: true,
            enable_typo_correction: true,
            handwriting_show_pinyin: true,
            ascii_default_apps: vec![
                "com.apple.Terminal".to_string(),
                "com.googlecode.iterm2".to_string(),
                "com.youdroid.xTerm".to_string(),
                "dev.warp.Warp-Stable".to_string(),
                "net.kovidgoyal.kitty".to_string(),
                "com.mitchellh.ghostty".to_string(),
                "com.microsoft.VSCode".to_string(),
                "com.jetbrains.intellij".to_string(),
                "WindowsTerminal.exe".to_string(),
                "wt.exe".to_string(),
                "cmd.exe".to_string(),
                "powershell.exe".to_string(),
                "pwsh.exe".to_string(),
                "conhost.exe".to_string(),
                "mintty.exe".to_string(),
                "wezterm-gui.exe".to_string(),
                "alacritty.exe".to_string(),
                "Code.exe".to_string(),
                "devenv.exe".to_string(),
                "idea64.exe".to_string(),
            ],
            tuning: DecoderTuning::default(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn config_json_roundtrips_u32_fuzzy_flags() {
        let json = r#"{"pinyin_schema":"xiaohe","fuzzy_flags":5,"charset":"traditional"}"#;
        let cfg: EngineConfig = serde_json::from_str(json).unwrap();
        assert_eq!(cfg.pinyin_schema, PinyinSchema::Xiaohe);
        assert_eq!(cfg.fuzzy_flags.bits(), 5);
        assert_eq!(cfg.charset, CharsetMode::Traditional);
    }
}
