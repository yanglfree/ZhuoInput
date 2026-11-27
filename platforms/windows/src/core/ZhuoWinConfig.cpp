#include "ZhuoWinConfig.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <map>
#include <sstream>

namespace zhuo::win {

namespace {

enum class JsonType { Null, Bool, Number, String, Array, Object };

struct JsonValue {
    JsonType type = JsonType::Null;
    bool bool_val = false;
    double num_val = 0.0;
    std::string str_val;
    std::vector<JsonValue> arr_val;
    std::map<std::string, JsonValue> obj_val;
};

class JsonParser {
public:
    explicit JsonParser(const std::string& src) : s_(src) {}

    bool Parse(JsonValue& out) {
        SkipWs();
        if (!ParseValue(out)) return false;
        SkipWs();
        return pos_ == s_.size();
    }

private:
    void SkipWs() {
        while (pos_ < s_.size() && (s_[pos_] == ' ' || s_[pos_] == '\t' || s_[pos_] == '\n' || s_[pos_] == '\r')) {
            ++pos_;
        }
    }

    bool Consume(char ch) {
        SkipWs();
        if (pos_ < s_.size() && s_[pos_] == ch) {
            ++pos_;
            return true;
        }
        return false;
    }

    bool ParseValue(JsonValue& out) {
        SkipWs();
        if (pos_ >= s_.size()) return false;
        const char ch = s_[pos_];
        if (ch == '{') return ParseObject(out);
        if (ch == '[') return ParseArray(out);
        if (ch == '"') {
            out = JsonValue{};
            out.type = JsonType::String;
            return ParseString(out.str_val);
        }
        if (ch == 't') {
            if (s_.compare(pos_, 4, "true") == 0) {
                pos_ += 4;
                out = JsonValue{};
                out.type = JsonType::Bool;
                out.bool_val = true;
                return true;
            }
            return false;
        }
        if (ch == 'f') {
            if (s_.compare(pos_, 5, "false") == 0) {
                pos_ += 5;
                out = JsonValue{};
                out.type = JsonType::Bool;
                out.bool_val = false;
                return true;
            }
            return false;
        }
        if (ch == 'n') {
            if (s_.compare(pos_, 4, "null") == 0) {
                pos_ += 4;
                out = JsonValue{};
                out.type = JsonType::Null;
                return true;
            }
            return false;
        }
        if (ch == '-' || std::isdigit(static_cast<unsigned char>(ch))) {
            return ParseNumber(out);
        }
        return false;
    }

    bool ParseString(std::string& out) {
        if (pos_ >= s_.size() || s_[pos_] != '"') return false;
        ++pos_;
        out.clear();
        while (pos_ < s_.size()) {
            const char ch = s_[pos_++];
            if (ch == '"') return true;
            if (ch == '\\') {
                if (pos_ >= s_.size()) return false;
                const char esc = s_[pos_++];
                switch (esc) {
                    case '"': out.push_back('"'); break;
                    case '\\': out.push_back('\\'); break;
                    case '/': out.push_back('/'); break;
                    case 'b': out.push_back('\b'); break;
                    case 'f': out.push_back('\f'); break;
                    case 'n': out.push_back('\n'); break;
                    case 'r': out.push_back('\r'); break;
                    case 't': out.push_back('\t'); break;
                    case 'u': {
                        if (pos_ + 4 > s_.size()) return false;
                        uint32_t cp = 0;
                        for (int i = 0; i < 4; ++i) {
                            const char h = s_[pos_++];
                            cp <<= 4;
                            if (h >= '0' && h <= '9') cp |= static_cast<uint32_t>(h - '0');
                            else if (h >= 'a' && h <= 'f') cp |= static_cast<uint32_t>(h - 'a' + 10);
                            else if (h >= 'A' && h <= 'F') cp |= static_cast<uint32_t>(h - 'A' + 10);
                            else return false;
                        }
                        if (cp < 0x80) {
                            out.push_back(static_cast<char>(cp));
                        } else if (cp < 0x800) {
                            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
                            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
                        } else {
                            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
                            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
                            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
                        }
                        break;
                    }
                    default:
                        return false;
                }
            } else {
                out.push_back(ch);
            }
        }
        return false;
    }

    bool ParseNumber(JsonValue& out) {
        const size_t start = pos_;
        if (s_[pos_] == '-') ++pos_;
        while (pos_ < s_.size() && std::isdigit(static_cast<unsigned char>(s_[pos_]))) ++pos_;
        if (pos_ < s_.size() && s_[pos_] == '.') {
            ++pos_;
            while (pos_ < s_.size() && std::isdigit(static_cast<unsigned char>(s_[pos_]))) ++pos_;
        }
        if (pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
            ++pos_;
            if (pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-')) ++pos_;
            while (pos_ < s_.size() && std::isdigit(static_cast<unsigned char>(s_[pos_]))) ++pos_;
        }
        const std::string sub = s_.substr(start, pos_ - start);
        char* endptr = nullptr;
        const double val = std::strtod(sub.c_str(), &endptr);
        if (endptr == sub.c_str()) return false;
        out = JsonValue{};
        out.type = JsonType::Number;
        out.num_val = val;
        return true;
    }

    bool ParseArray(JsonValue& out) {
        if (!Consume('[')) return false;
        out = JsonValue{};
        out.type = JsonType::Array;
        SkipWs();
        if (pos_ < s_.size() && s_[pos_] == ']') {
            ++pos_;
            return true;
        }
        while (true) {
            JsonValue item;
            if (!ParseValue(item)) return false;
            out.arr_val.push_back(std::move(item));
            SkipWs();
            if (pos_ < s_.size() && s_[pos_] == ',') {
                ++pos_;
                continue;
            }
            if (pos_ < s_.size() && s_[pos_] == ']') {
                ++pos_;
                return true;
            }
            return false;
        }
    }

    bool ParseObject(JsonValue& out) {
        if (!Consume('{')) return false;
        out = JsonValue{};
        out.type = JsonType::Object;
        SkipWs();
        if (pos_ < s_.size() && s_[pos_] == '}') {
            ++pos_;
            return true;
        }
        while (true) {
            SkipWs();
            std::string key;
            if (!ParseString(key)) return false;
            if (!Consume(':')) return false;
            JsonValue val;
            if (!ParseValue(val)) return false;
            out.obj_val[std::move(key)] = std::move(val);
            SkipWs();
            if (pos_ < s_.size() && s_[pos_] == ',') {
                ++pos_;
                continue;
            }
            if (pos_ < s_.size() && s_[pos_] == '}') {
                ++pos_;
                return true;
            }
            return false;
        }
    }

    const std::string& s_;
    size_t pos_ = 0;
};

std::string EscapeJsonString(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 8);
    out.push_back('"');
    for (unsigned char ch : s) {
        switch (ch) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (ch < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", ch);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(ch));
                }
                break;
        }
    }
    out.push_back('"');
    return out;
}

std::string OrientationToString(CandidateOrientationPref o) {
    return o == CandidateOrientationPref::Vertical ? "vertical" : "horizontal";
}

CandidateOrientationPref OrientationFromString(const std::string& s) {
    return s == "vertical" ? CandidateOrientationPref::Vertical : CandidateOrientationPref::Horizontal;
}

std::string ThemeToString(CandidateThemePref t) {
    switch (t) {
        case CandidateThemePref::SogouBlue: return "sogou_blue";
        case CandidateThemePref::InkDark: return "ink_dark";
        case CandidateThemePref::WarmPaper: return "warm_paper";
        case CandidateThemePref::SystemVibrancy:
        default:
            return "system_vibrancy";
    }
}

CandidateThemePref ThemeFromString(const std::string& s) {
    if (s == "sogou_blue") return CandidateThemePref::SogouBlue;
    if (s == "ink_dark") return CandidateThemePref::InkDark;
    if (s == "warm_paper") return CandidateThemePref::WarmPaper;
    return CandidateThemePref::SystemVibrancy;
}

std::string Trim(const std::string& s) {
    size_t start = 0;
    while (start < s.size() && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r' || s[start] == '\n')) ++start;
    size_t end = s.size();
    while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\r' || s[end - 1] == '\n')) --end;
    return s.substr(start, end - start);
}

std::string ToLowerAscii(std::string s) {
    for (char& ch : s) {
        if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
    }
    return s;
}

std::string ReadTextFile(const std::filesystem::path& p) {
    std::ifstream in(p, std::ios::binary);
    if (!in) return {};
    std::ostringstream ss;
    ss << in.rdbuf();
    return ss.str();
}

bool WriteTextFileAtomic(const std::filesystem::path& p, const std::string& content) {
    std::error_code ec;
    std::filesystem::create_directories(p.parent_path(), ec);
    const std::filesystem::path tmp = p.string() + ".tmp";
    {
        std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
        if (!out) return false;
        out.write(content.data(), static_cast<std::streamsize>(content.size()));
        out.flush();
        if (!out) return false;
    }
    std::filesystem::rename(tmp, p, ec);
    if (ec) {
        std::filesystem::remove(p, ec);
        ec.clear();
        std::filesystem::rename(tmp, p, ec);
    }
    return !ec;
}

} // namespace

WinAppConfig ParseWinAppConfigJson(const std::string& json) {
    WinAppConfig cfg;
    JsonValue root;
    if (!JsonParser(json).Parse(root) || root.type != JsonType::Object) {
        return cfg;
    }

    auto get_str = [&](const char* k, std::string& dst) {
        auto it = root.obj_val.find(k);
        if (it != root.obj_val.end() && it->second.type == JsonType::String) {
            dst = it->second.str_val;
        }
    };
    auto get_bool = [&](const char* k, bool& dst) {
        auto it = root.obj_val.find(k);
        if (it != root.obj_val.end() && it->second.type == JsonType::Bool) {
            dst = it->second.bool_val;
        }
    };
    auto get_u32 = [&](const char* k, uint32_t& dst) {
        auto it = root.obj_val.find(k);
        if (it != root.obj_val.end() && it->second.type == JsonType::Number && it->second.num_val >= 0.0) {
            dst = static_cast<uint32_t>(it->second.num_val);
        }
    };
    auto get_i32 = [&](const char* k, int32_t& dst) {
        auto it = root.obj_val.find(k);
        if (it != root.obj_val.end() && it->second.type == JsonType::Number) {
            dst = static_cast<int32_t>(it->second.num_val);
        }
    };
    auto get_double = [&](const char* k, double& dst) {
        auto it = root.obj_val.find(k);
        if (it != root.obj_val.end() && it->second.type == JsonType::Number) {
            dst = it->second.num_val;
        }
    };

    get_str("pinyin_schema", cfg.pinyin_schema);
    get_u32("fuzzy_flags", cfg.fuzzy_flags);
    get_str("charset", cfg.charset);
    get_str("punctuation_mode", cfg.punctuation_mode);
    get_bool("smart_numeric_punct", cfg.smart_numeric_punct);
    {
        auto it = root.obj_val.find("page_size");
        if (it != root.obj_val.end() && it->second.type == JsonType::Number) {
            cfg.page_size = std::clamp(static_cast<int32_t>(it->second.num_val), 5, 9);
        }
    }
    get_str("shift_toggle_action", cfg.shift_toggle_action);
    get_str("arrow_keys_mode", cfg.arrow_keys_mode);
    get_bool("auto_english_camelcase", cfg.auto_english_camelcase);
    get_bool("enable_english_candidates", cfg.enable_english_candidates);
    get_bool("enable_v_mode", cfg.enable_v_mode);
    get_bool("enable_macros", cfg.enable_macros);
    get_bool("enable_abbrev_pinyin", cfg.enable_abbrev_pinyin);
    get_bool("enable_typo_correction", cfg.enable_typo_correction);

    if (auto it = root.obj_val.find("ascii_default_apps"); it != root.obj_val.end() && it->second.type == JsonType::Array) {
        std::vector<std::string> apps;
        for (const auto& item : it->second.arr_val) {
            if (item.type == JsonType::String && !item.str_val.empty()) {
                apps.push_back(item.str_val);
            }
        }
        cfg.ascii_default_apps = std::move(apps);
    }

    std::string orient;
    get_str("candidate_orientation", orient);
    if (!orient.empty()) cfg.candidate_orientation = OrientationFromString(orient);

    std::string theme;
    get_str("candidate_theme", theme);
    if (!theme.empty()) cfg.candidate_theme = ThemeFromString(theme);

    get_double("candidate_font_size", cfg.candidate_font_size);
    cfg.candidate_font_size = std::clamp(cfg.candidate_font_size, 12.0, 22.0);
    get_bool("show_hud_badge", cfg.show_hud_badge);
    get_bool("show_status_bar", cfg.show_status_bar);
    get_i32("status_bar_x", cfg.status_bar_x);
    get_i32("status_bar_y", cfg.status_bar_y);
    get_bool("auto_start_broker", cfg.auto_start_broker);
    get_bool("auto_check_updates", cfg.auto_check_updates);
    get_str("update_manifest_url", cfg.update_manifest_url);

    get_bool("screenshot_enabled", cfg.screenshot_enabled);
    get_u32("screenshot_vk", cfg.screenshot_vk);
    get_u32("screenshot_modifiers", cfg.screenshot_modifiers);
    get_str("screenshot_action", cfg.screenshot_action);
    get_bool("screenshot_highlight_windows", cfg.screenshot_highlight_windows);
    get_bool("screenshot_play_sound", cfg.screenshot_play_sound);
    get_str("screenshot_ink_color", cfg.screenshot_ink_color);
    get_double("screenshot_ink_width", cfg.screenshot_ink_width);
    cfg.screenshot_ink_width = std::clamp(cfg.screenshot_ink_width, 1.0, 16.0);

    return cfg;
}

std::string SerializeEngineConfigJson(const WinAppConfig& cfg) {
    std::ostringstream ss;
    ss << "{";
    ss << "\"pinyin_schema\":" << EscapeJsonString(cfg.pinyin_schema) << ",";
    ss << "\"fuzzy_flags\":" << cfg.fuzzy_flags << ",";
    ss << "\"charset\":" << EscapeJsonString(cfg.charset) << ",";
    ss << "\"punctuation_mode\":" << EscapeJsonString(cfg.punctuation_mode) << ",";
    ss << "\"smart_numeric_punct\":" << (cfg.smart_numeric_punct ? "true" : "false") << ",";
    ss << "\"page_size\":" << std::clamp(cfg.page_size, 5, 9) << ",";
    ss << "\"shift_toggle_action\":" << EscapeJsonString(cfg.shift_toggle_action) << ",";
    ss << "\"arrow_keys_mode\":" << EscapeJsonString(cfg.arrow_keys_mode) << ",";
    ss << "\"auto_english_camelcase\":" << (cfg.auto_english_camelcase ? "true" : "false") << ",";
    ss << "\"enable_english_candidates\":" << (cfg.enable_english_candidates ? "true" : "false") << ",";
    ss << "\"enable_v_mode\":" << (cfg.enable_v_mode ? "true" : "false") << ",";
    ss << "\"enable_macros\":" << (cfg.enable_macros ? "true" : "false") << ",";
    ss << "\"enable_abbrev_pinyin\":" << (cfg.enable_abbrev_pinyin ? "true" : "false") << ",";
    ss << "\"enable_typo_correction\":" << (cfg.enable_typo_correction ? "true" : "false") << ",";
    ss << "\"ascii_default_apps\":[";
    for (size_t i = 0; i < cfg.ascii_default_apps.size(); ++i) {
        if (i > 0) ss << ",";
        ss << EscapeJsonString(cfg.ascii_default_apps[i]);
    }
    ss << "]";
    ss << "}";
    return ss.str();
}

std::string SerializeWinAppConfigJson(const WinAppConfig& cfg) {
    std::ostringstream ss;
    ss << "{\n";
    ss << "  \"pinyin_schema\": " << EscapeJsonString(cfg.pinyin_schema) << ",\n";
    ss << "  \"fuzzy_flags\": " << cfg.fuzzy_flags << ",\n";
    ss << "  \"charset\": " << EscapeJsonString(cfg.charset) << ",\n";
    ss << "  \"punctuation_mode\": " << EscapeJsonString(cfg.punctuation_mode) << ",\n";
    ss << "  \"smart_numeric_punct\": " << (cfg.smart_numeric_punct ? "true" : "false") << ",\n";
    ss << "  \"page_size\": " << std::clamp(cfg.page_size, 5, 9) << ",\n";
    ss << "  \"shift_toggle_action\": " << EscapeJsonString(cfg.shift_toggle_action) << ",\n";
    ss << "  \"arrow_keys_mode\": " << EscapeJsonString(cfg.arrow_keys_mode) << ",\n";
    ss << "  \"auto_english_camelcase\": " << (cfg.auto_english_camelcase ? "true" : "false") << ",\n";
    ss << "  \"enable_english_candidates\": " << (cfg.enable_english_candidates ? "true" : "false") << ",\n";
    ss << "  \"enable_v_mode\": " << (cfg.enable_v_mode ? "true" : "false") << ",\n";
    ss << "  \"enable_macros\": " << (cfg.enable_macros ? "true" : "false") << ",\n";
    ss << "  \"enable_abbrev_pinyin\": " << (cfg.enable_abbrev_pinyin ? "true" : "false") << ",\n";
    ss << "  \"enable_typo_correction\": " << (cfg.enable_typo_correction ? "true" : "false") << ",\n";
    ss << "  \"ascii_default_apps\": [";
    for (size_t i = 0; i < cfg.ascii_default_apps.size(); ++i) {
        if (i > 0) ss << ", ";
        ss << EscapeJsonString(cfg.ascii_default_apps[i]);
    }
    ss << "],\n";
    ss << "  \"candidate_orientation\": " << EscapeJsonString(OrientationToString(cfg.candidate_orientation)) << ",\n";
    ss << "  \"candidate_theme\": " << EscapeJsonString(ThemeToString(cfg.candidate_theme)) << ",\n";
    ss << "  \"candidate_font_size\": " << cfg.candidate_font_size << ",\n";
    ss << "  \"show_hud_badge\": " << (cfg.show_hud_badge ? "true" : "false") << ",\n";
    ss << "  \"show_status_bar\": " << (cfg.show_status_bar ? "true" : "false") << ",\n";
    ss << "  \"status_bar_x\": " << cfg.status_bar_x << ",\n";
    ss << "  \"status_bar_y\": " << cfg.status_bar_y << ",\n";
    ss << "  \"auto_start_broker\": " << (cfg.auto_start_broker ? "true" : "false") << ",\n";
    ss << "  \"auto_check_updates\": " << (cfg.auto_check_updates ? "true" : "false") << ",\n";
    ss << "  \"update_manifest_url\": " << EscapeJsonString(cfg.update_manifest_url) << ",\n";
    ss << "  \"screenshot_enabled\": " << (cfg.screenshot_enabled ? "true" : "false") << ",\n";
    ss << "  \"screenshot_vk\": " << cfg.screenshot_vk << ",\n";
    ss << "  \"screenshot_modifiers\": " << cfg.screenshot_modifiers << ",\n";
    ss << "  \"screenshot_action\": " << EscapeJsonString(cfg.screenshot_action) << ",\n";
    ss << "  \"screenshot_highlight_windows\": " << (cfg.screenshot_highlight_windows ? "true" : "false") << ",\n";
    ss << "  \"screenshot_play_sound\": " << (cfg.screenshot_play_sound ? "true" : "false") << ",\n";
    ss << "  \"screenshot_ink_color\": " << EscapeJsonString(cfg.screenshot_ink_color) << ",\n";
    ss << "  \"screenshot_ink_width\": " << cfg.screenshot_ink_width << "\n";
    ss << "}\n";
    return ss.str();
}

DictionaryStatsDto ParseDictionaryStatsJson(const std::string& json) {
    DictionaryStatsDto stats;
    JsonValue root;
    if (!JsonParser(json).Parse(root) || root.type != JsonType::Object) return stats;
    auto get_u64 = [&](const char* k, uint64_t& dst) {
        auto it = root.obj_val.find(k);
        if (it != root.obj_val.end() && it->second.type == JsonType::Number && it->second.num_val >= 0.0) {
            dst = static_cast<uint64_t>(it->second.num_val);
        }
    };
    get_u64("systemEntries", stats.system_entries);
    get_u64("systemBigrams", stats.system_bigrams);
    get_u64("userWords", stats.user_words);
    get_u64("userCommits", stats.user_commits);
    get_u64("userBigrams", stats.user_bigrams);
    get_u64("suppressedWords", stats.suppressed_words);
    get_u64("customPhrases", stats.custom_phrases);
    return stats;
}

std::vector<CustomPhraseItem> ParseCustomPhrasesTsv(const std::string& tsv) {
    std::vector<CustomPhraseItem> items;
    std::istringstream ss(tsv);
    std::string line;
    while (std::getline(ss, line)) {
        const std::string trimmed = Trim(line);
        if (trimmed.empty() || trimmed[0] == '#') continue;
        const size_t t1 = trimmed.find('\t');
        if (t1 == std::string::npos) continue;
        const size_t t2 = trimmed.find('\t', t1 + 1);
        CustomPhraseItem item;
        item.code = ToLowerAscii(Trim(trimmed.substr(0, t1)));
        if (t2 == std::string::npos) {
            item.text = Trim(trimmed.substr(t1 + 1));
            item.rank = 1;
        } else {
            item.text = Trim(trimmed.substr(t1 + 1, t2 - t1 - 1));
            const std::string rank_str = Trim(trimmed.substr(t2 + 1));
            item.rank = rank_str.empty() ? 1 : std::max(1, std::atoi(rank_str.c_str()));
        }
        if (!item.code.empty() && !item.text.empty()) {
            items.push_back(std::move(item));
        }
    }
    return items;
}

std::string SerializeCustomPhrasesTsv(const std::vector<CustomPhraseItem>& items) {
    std::ostringstream ss;
    ss << "# ZhuoInput Custom Phrases (code<TAB>text<TAB>rank)\n";
    for (const auto& item : items) {
        const std::string c = ToLowerAscii(Trim(item.code));
        const std::string t = Trim(item.text);
        if (!c.empty() && !t.empty()) {
            ss << c << '\t' << t << '\t' << std::max(1, item.rank) << '\n';
        }
    }
    return ss.str();
}

std::string DefaultCustomPhrasesTsv() {
    return "# code\ttext\trank\n"
           "yx\tyoudroid@example.com\t1\n"
           "dz\t\xE5\x8C\x97\xE4\xBA\xAC\xE5\xB8\x82\xE6\xB5\xB7\xE6\xB7\x80\xE5\x8C\xBA\t1\n"
           "zime\tZhuoInput \xE5\x8D\x93\xE8\xBE\x93\xE5\x85\xA5\xE6\xB3\x95\t1\n";
}

WinAppConfig LoadWinAppConfigFromDir(const std::string& user_dir) {
    const std::filesystem::path cfg_path = std::filesystem::path(user_dir) / "config.json";
    if (std::filesystem::exists(cfg_path)) {
        const std::string content = ReadTextFile(cfg_path);
        if (!content.empty()) {
            return ParseWinAppConfigJson(content);
        }
    }
    WinAppConfig def;
    SaveWinAppConfigToDir(user_dir, def);
    return def;
}

bool SaveWinAppConfigToDir(const std::string& user_dir, const WinAppConfig& cfg) {
    const std::filesystem::path cfg_path = std::filesystem::path(user_dir) / "config.json";
    return WriteTextFileAtomic(cfg_path, SerializeWinAppConfigJson(cfg));
}

std::vector<CustomPhraseItem> LoadCustomPhrasesFromDir(const std::string& user_dir) {
    const std::filesystem::path cp_path = std::filesystem::path(user_dir) / "custom_phrases.tsv";
    if (!std::filesystem::exists(cp_path)) {
        WriteTextFileAtomic(cp_path, DefaultCustomPhrasesTsv());
    }
    return ParseCustomPhrasesTsv(ReadTextFile(cp_path));
}

bool SaveCustomPhrasesToDir(const std::string& user_dir, const std::vector<CustomPhraseItem>& items, std::string* out_tsv) {
    const std::string tsv = SerializeCustomPhrasesTsv(items);
    if (out_tsv) *out_tsv = tsv;
    const std::filesystem::path cp_path = std::filesystem::path(user_dir) / "custom_phrases.tsv";
    return WriteTextFileAtomic(cp_path, tsv);
}

} // namespace zhuo::win
