#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace zhuo::win {

struct CustomPhraseItem {
    std::string code;
    std::string text;
    int32_t rank = 1;
};

struct DictionaryStatsDto {
    uint64_t system_entries = 0;
    uint64_t system_bigrams = 0;
    uint64_t user_words = 0;
    uint64_t user_commits = 0;
    uint64_t user_bigrams = 0;
    uint64_t suppressed_words = 0;
    uint64_t custom_phrases = 0;
};

enum class CandidateOrientationPref : uint8_t {
    Horizontal = 0,
    Vertical = 1,
};

enum class CandidateThemePref : uint8_t {
    SystemVibrancy = 0,
    SogouBlue = 1,
    InkDark = 2,
    WarmPaper = 3,
};

struct WinAppConfig {
    // Engine fields (aligned 1:1 with EngineConfig in zhuo-core)
    std::string pinyin_schema = "full_pinyin";
    uint32_t fuzzy_flags = 0;
    std::string charset = "simplified";
    std::string punctuation_mode = "chinese";
    bool smart_numeric_punct = true;
    int32_t page_size = 7;
    std::string shift_toggle_action = "commit_raw_ascii";
    std::string arrow_keys_mode = "candidate_highlight";
    bool auto_english_camelcase = true;
    bool enable_english_candidates = true;
    bool enable_v_mode = true;
    bool enable_macros = true;
    bool enable_abbrev_pinyin = true;
    bool enable_typo_correction = true;
    std::vector<std::string> ascii_default_apps = {
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.youdroid.xTerm",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "com.microsoft.VSCode",
        "com.jetbrains.intellij",
        "WindowsTerminal.exe",
        "wt.exe",
        "cmd.exe",
        "powershell.exe",
        "pwsh.exe",
        "conhost.exe",
        "mintty.exe",
        "wezterm-gui.exe",
        "alacritty.exe",
        "Code.exe",
        "devenv.exe",
        "idea64.exe",
    };

    // Windows UI preferences
    CandidateOrientationPref candidate_orientation = CandidateOrientationPref::Horizontal;
    CandidateThemePref candidate_theme = CandidateThemePref::SystemVibrancy;
    double candidate_font_size = 15.0;
    bool show_hud_badge = true;
    bool show_status_bar = true;
    int32_t status_bar_x = -1;
    int32_t status_bar_y = -1;
    bool auto_start_broker = true;

    // Agent-style Auto Update preferences
    bool auto_check_updates = true;
    std::string update_manifest_url;

    // WeChat-style Screenshot preferences
    bool screenshot_enabled = true;
    uint32_t screenshot_vk = 0x41;       // 'A'
    uint32_t screenshot_modifiers = 0x3; // MOD_ALT (1) | MOD_CONTROL (2)
    std::string screenshot_action = "copy_to_clipboard";
    bool screenshot_highlight_windows = true;
    bool screenshot_play_sound = true;
    std::string screenshot_ink_color = "FF3B30";
    double screenshot_ink_width = 4.0;
};

WinAppConfig ParseWinAppConfigJson(const std::string& json);
std::string SerializeWinAppConfigJson(const WinAppConfig& cfg);
std::string SerializeEngineConfigJson(const WinAppConfig& cfg);

DictionaryStatsDto ParseDictionaryStatsJson(const std::string& json);

std::vector<CustomPhraseItem> ParseCustomPhrasesTsv(const std::string& tsv);
std::string SerializeCustomPhrasesTsv(const std::vector<CustomPhraseItem>& items);
std::string DefaultCustomPhrasesTsv();

WinAppConfig LoadWinAppConfigFromDir(const std::string& user_dir);
bool SaveWinAppConfigToDir(const std::string& user_dir, const WinAppConfig& cfg);

std::vector<CustomPhraseItem> LoadCustomPhrasesFromDir(const std::string& user_dir);
bool SaveCustomPhrasesToDir(const std::string& user_dir, const std::vector<CustomPhraseItem>& items, std::string* out_tsv = nullptr);

} // namespace zhuo::win
