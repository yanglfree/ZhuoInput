#include "ZhuoUpdateCore.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <map>
#include <sstream>
#include <vector>

namespace zhuo::win {

namespace {

enum class UJsonType { Null, Bool, Number, String, Array, Object };

struct UJsonValue {
    UJsonType type = UJsonType::Null;
    bool bool_val = false;
    double num_val = 0.0;
    std::string str_val;
    std::vector<UJsonValue> arr_val;
    std::map<std::string, UJsonValue> obj_val;
};

class UJsonParser {
public:
    explicit UJsonParser(const std::string& src) : s_(src) {}

    bool Parse(UJsonValue& out) {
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

    bool ParseValue(UJsonValue& out) {
        SkipWs();
        if (pos_ >= s_.size()) return false;
        const char ch = s_[pos_];
        if (ch == '{') return ParseObject(out);
        if (ch == '[') return ParseArray(out);
        if (ch == '"') {
            out = UJsonValue{};
            out.type = UJsonType::String;
            return ParseString(out.str_val);
        }
        if (ch == 't' && s_.compare(pos_, 4, "true") == 0) {
            pos_ += 4;
            out = UJsonValue{};
            out.type = UJsonType::Bool;
            out.bool_val = true;
            return true;
        }
        if (ch == 'f' && s_.compare(pos_, 5, "false") == 0) {
            pos_ += 5;
            out = UJsonValue{};
            out.type = UJsonType::Bool;
            out.bool_val = false;
            return true;
        }
        if (ch == 'n' && s_.compare(pos_, 4, "null") == 0) {
            pos_ += 4;
            out = UJsonValue{};
            out.type = UJsonType::Null;
            return true;
        }
        if (ch == '-' || std::isdigit(static_cast<unsigned char>(ch))) {
            return ParseNumber(out);
        }
        return false;
    }

    static void AppendUtf8(uint32_t cp, std::string& out) {
        if (cp < 0x80) {
            out.push_back(static_cast<char>(cp));
        } else if (cp < 0x800) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }

    bool ParseHex4(uint32_t& out) {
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
        out = cp;
        return true;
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
                        uint32_t cp = 0;
                        if (!ParseHex4(cp)) return false;
                        if (cp >= 0xD800 && cp <= 0xDBFF && pos_ + 2 <= s_.size() && s_[pos_] == '\\' && s_[pos_ + 1] == 'u') {
                            const size_t saved = pos_;
                            pos_ += 2;
                            uint32_t low = 0;
                            if (ParseHex4(low) && low >= 0xDC00 && low <= 0xDFFF) {
                                cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
                            } else {
                                pos_ = saved;
                            }
                        }
                        AppendUtf8(cp, out);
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

    bool ParseNumber(UJsonValue& out) {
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
        out = UJsonValue{};
        out.type = UJsonType::Number;
        out.num_val = val;
        return true;
    }

    bool ParseArray(UJsonValue& out) {
        if (!Consume('[')) return false;
        out = UJsonValue{};
        out.type = UJsonType::Array;
        SkipWs();
        if (pos_ < s_.size() && s_[pos_] == ']') {
            ++pos_;
            return true;
        }
        while (true) {
            UJsonValue item;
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

    bool ParseObject(UJsonValue& out) {
        if (!Consume('{')) return false;
        out = UJsonValue{};
        out.type = UJsonType::Object;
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
            UJsonValue val;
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

const UJsonValue* FindField(const UJsonValue& obj, const char* key) {
    if (obj.type != UJsonType::Object) return nullptr;
    auto it = obj.obj_val.find(key);
    return it == obj.obj_val.end() ? nullptr : &it->second;
}

std::string ReadStringField(const UJsonValue& obj, const char* key) {
    const UJsonValue* v = FindField(obj, key);
    return (v && v->type == UJsonType::String) ? v->str_val : std::string();
}

uint64_t ReadU64Field(const UJsonValue& obj, const char* key) {
    const UJsonValue* v = FindField(obj, key);
    return (v && v->type == UJsonType::Number && v->num_val >= 0.0) ? static_cast<uint64_t>(v->num_val) : 0ULL;
}

bool IsAllDigits(const std::string& s) {
    if (s.empty()) return false;
    for (unsigned char c : s) {
        if (c < '0' || c > '9') return false;
    }
    return true;
}

std::vector<std::string> SplitDots(const std::string& s) {
    std::vector<std::string> parts;
    size_t start = 0;
    while (start <= s.size()) {
        const size_t dot = s.find('.', start);
        if (dot == std::string::npos) {
            parts.push_back(s.substr(start));
            break;
        }
        parts.push_back(s.substr(start, dot - start));
        start = dot + 1;
    }
    return parts;
}

std::string ToLowerStr(std::string s) {
    for (char& ch : s) {
        if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
    }
    return s;
}

bool StartsWithCaseInsensitive(const std::string& s, const std::string& prefix) {
    if (s.size() < prefix.size()) return false;
    for (size_t i = 0; i < prefix.size(); ++i) {
        const char a = static_cast<char>(std::tolower(static_cast<unsigned char>(s[i])));
        const char b = static_cast<char>(std::tolower(static_cast<unsigned char>(prefix[i])));
        if (a != b) return false;
    }
    return true;
}

std::string FilenameFromUrl(const std::string& url) {
    const size_t q = url.find_first_of("?#");
    const std::string clean = (q == std::string::npos) ? url : url.substr(0, q);
    const size_t slash = clean.find_last_of('/');
    if (slash == std::string::npos || slash + 1 >= clean.size()) return {};
    return clean.substr(slash + 1);
}

} // namespace

SemVer ParseSemVer(const std::string& raw) {
    SemVer out;
    size_t start = 0;
    while (start < raw.size() && (raw[start] == ' ' || raw[start] == '\t' || raw[start] == 'v' || raw[start] == 'V')) {
        ++start;
    }
    size_t end = raw.size();
    while (end > start && (raw[end - 1] == ' ' || raw[end - 1] == '\t' || raw[end - 1] == '\r' || raw[end - 1] == '\n')) {
        --end;
    }
    if (start >= end) return out;
    std::string trimmed = raw.substr(start, end - start);

    const size_t plus = trimmed.find('+');
    if (plus != std::string::npos) {
        trimmed = trimmed.substr(0, plus);
    }
    const size_t dash = trimmed.find('-');
    std::string core = (dash == std::string::npos) ? trimmed : trimmed.substr(0, dash);
    if (dash != std::string::npos) {
        out.prerelease = trimmed.substr(dash + 1);
    }

    const auto parts = SplitDots(core);
    if (parts.size() < 2 || parts.size() > 3) return SemVer{};
    if (!IsAllDigits(parts[0]) || !IsAllDigits(parts[1])) return SemVer{};
    if (parts.size() == 3 && !IsAllDigits(parts[2])) return SemVer{};

    out.major = std::atoi(parts[0].c_str());
    out.minor = std::atoi(parts[1].c_str());
    out.patch = (parts.size() == 3) ? std::atoi(parts[2].c_str()) : 0;
    out.valid = true;
    return out;
}

int CompareSemVer(const SemVer& a, const SemVer& b) {
    if (a.major != b.major) return (a.major < b.major) ? -1 : 1;
    if (a.minor != b.minor) return (a.minor < b.minor) ? -1 : 1;
    if (a.patch != b.patch) return (a.patch < b.patch) ? -1 : 1;

    const bool a_pre = !a.prerelease.empty();
    const bool b_pre = !b.prerelease.empty();
    if (!a_pre && !b_pre) return 0;
    if (!a_pre && b_pre) return 1;
    if (a_pre && !b_pre) return -1;

    const auto pa = SplitDots(a.prerelease);
    const auto pb = SplitDots(b.prerelease);
    const size_t n = std::min(pa.size(), pb.size());
    for (size_t i = 0; i < n; ++i) {
        const bool da = IsAllDigits(pa[i]);
        const bool db = IsAllDigits(pb[i]);
        if (da && db) {
            const long va = std::atol(pa[i].c_str());
            const long vb = std::atol(pb[i].c_str());
            if (va != vb) return (va < vb) ? -1 : 1;
        } else if (da != db) {
            return da ? -1 : 1;
        } else if (pa[i] != pb[i]) {
            return (pa[i] < pb[i]) ? -1 : 1;
        }
    }
    if (pa.size() == pb.size()) return 0;
    return (pa.size() < pb.size()) ? -1 : 1;
}

bool IsRemoteVersionNewer(const std::string& current_ver, const std::string& remote_ver) {
    const SemVer cur = ParseSemVer(current_ver);
    const SemVer rem = ParseSemVer(remote_ver);
    if (!cur.valid || !rem.valid) return false;
    return CompareSemVer(rem, cur) > 0;
}

std::string NormalizeSha256Hex(const std::string& raw) {
    std::string clean;
    clean.reserve(raw.size());
    for (unsigned char ch : raw) {
        if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') continue;
        if ((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')) {
            clean.push_back(static_cast<char>(ch));
        } else if (ch >= 'A' && ch <= 'F') {
            clean.push_back(static_cast<char>(ch - 'A' + 'a'));
        } else {
            return {};
        }
    }
    return (clean.size() == 64) ? clean : std::string();
}

std::string ResolveManifestAssetUrl(const std::string& base_manifest_url, const std::string& raw_url) {
    if (raw_url.empty()) return {};
    if (StartsWithCaseInsensitive(raw_url, "https://") || StartsWithCaseInsensitive(raw_url, "http://")) {
        return raw_url;
    }
    if (base_manifest_url.empty()) return raw_url;

    const size_t scheme_end = base_manifest_url.find("://");
    if (scheme_end == std::string::npos) return raw_url;
    const size_t path_start = base_manifest_url.find('/', scheme_end + 3);
    const std::string origin = (path_start == std::string::npos) ? base_manifest_url : base_manifest_url.substr(0, path_start);

    if (raw_url[0] == '/') {
        return origin + raw_url;
    }
    std::string rel = raw_url;
    if (rel.rfind("./", 0) == 0) {
        rel = rel.substr(2);
    }
    const size_t last_slash = base_manifest_url.find_last_of('/');
    if (last_slash == std::string::npos || last_slash < scheme_end + 3) {
        return origin + "/" + rel;
    }
    return base_manifest_url.substr(0, last_slash + 1) + rel;
}

bool IsAllowedUpdateDownloadUrl(const std::string& url) {
    if (StartsWithCaseInsensitive(url, "https://")) {
        return url.size() > 8;
    }
    if (StartsWithCaseInsensitive(url, "http://127.0.0.1") ||
        StartsWithCaseInsensitive(url, "http://localhost")) {
        return true;
    }
    return false;
}

bool ParseReleaseManifestJson(
    const std::string& json,
    const std::string& win_arch,
    const std::string& base_manifest_url,
    UpdateManifestAsset& out_asset,
    std::string* out_error
) {
    out_asset = UpdateManifestAsset{};
    auto fail = [&](const char* msg) -> bool {
        if (out_error) *out_error = msg;
        return false;
    };

    UJsonValue root;
    if (!UJsonParser(json).Parse(root) || root.type != UJsonType::Object) {
        return fail("invalid_manifest_json");
    }

    const std::string version = ReadStringField(root, "version");
    if (!ParseSemVer(version).valid) {
        return fail("invalid_manifest_version");
    }

    const std::string arch_lower = ToLowerStr(win_arch);
    const bool is_arm64 = (arch_lower == "arm64" || arch_lower == "aarch64");

    std::string raw_url;
    std::string filename;
    std::string sha256_raw;
    uint64_t size_bytes = 0;
    std::string notes = ReadStringField(root, "notes");

    const UJsonValue* platforms = FindField(root, "platforms");
    const UJsonValue* windows = platforms ? FindField(*platforms, "windows") : nullptr;
    if (windows && windows->type == UJsonType::Object) {
        const UJsonValue* entry = FindField(*windows, is_arm64 ? "secondary" : "primary");
        if (!entry || entry->type != UJsonType::Object) {
            entry = FindField(*windows, "primary");
        }
        if (!entry || entry->type != UJsonType::Object) {
            return fail("missing_windows_asset");
        }
        raw_url = ReadStringField(*entry, "url");
        filename = ReadStringField(*entry, "filename");
        sha256_raw = ReadStringField(*entry, "sha256");
        size_bytes = ReadU64Field(*entry, "sizeBytes");
        if (notes.empty()) notes = ReadStringField(*windows, "notes");
    } else {
        if (is_arm64) {
            raw_url = ReadStringField(root, "url_arm64");
            sha256_raw = ReadStringField(root, "sha256_arm64");
            filename = ReadStringField(root, "filename_arm64");
            size_bytes = ReadU64Field(root, "sizeBytes_arm64");
        } else {
            raw_url = ReadStringField(root, "url_x64");
            sha256_raw = ReadStringField(root, "sha256_x64");
            filename = ReadStringField(root, "filename_x64");
            size_bytes = ReadU64Field(root, "sizeBytes_x64");
        }
        if (raw_url.empty()) raw_url = ReadStringField(root, "url");
        if (sha256_raw.empty()) sha256_raw = ReadStringField(root, "sha256");
        if (filename.empty()) filename = ReadStringField(root, "filename");
        if (size_bytes == 0) size_bytes = ReadU64Field(root, "sizeBytes");
    }

    const std::string resolved_url = ResolveManifestAssetUrl(base_manifest_url, raw_url);
    if (!IsAllowedUpdateDownloadUrl(resolved_url)) {
        return fail("disallowed_download_url");
    }

    if (!sha256_raw.empty()) {
        const std::string normalized_hash = NormalizeSha256Hex(sha256_raw);
        if (normalized_hash.empty()) {
            return fail("invalid_sha256");
        }
        out_asset.sha256 = normalized_hash;
    }

    if (filename.empty()) {
        filename = FilenameFromUrl(resolved_url);
    }
    if (filename.empty()) {
        filename = is_arm64 ? ("ZhuoInputSetup-" + version + "-arm64.exe") : ("ZhuoInputSetup-" + version + "-x64.exe");
    }

    out_asset.version = version;
    out_asset.filename = filename;
    out_asset.download_url = resolved_url;
    out_asset.size_bytes = size_bytes;
    out_asset.notes = notes;
    return true;
}

std::string FormatUpdateStatusBarPill(const UpdateStateSnapshot& snap) {
    switch (snap.stage) {
        case UpdateStage::Available:
            return "\xE2\x86\x91 \xE5\x8D\x87\xE7\xBA\xA7 v" + snap.target_version;
        case UpdateStage::Downloading:
            if (snap.progress_pct >= 0) {
                return "\xE2\x86\x93 " + std::to_string(std::clamp(snap.progress_pct, 0, 100)) + "%";
            }
            return "\xE2\x86\x93 \xE4\xB8\x8B\xE8\xBD\xBD\xE4\xB8\xAD";
        case UpdateStage::ReadyToUpgrade:
            return "\xE2\x9A\xA1 \xE9\x87\x8D\xE5\x90\xAF\xE5\x8D\x87\xE7\xBA\xA7 v" + snap.target_version;
        case UpdateStage::Applying:
            return "\xE6\xAD\xA3\xE5\x9C\xA8\xE5\x8D\x87\xE7\xBA\xA7...";
        default:
            return {};
    }
}

std::string FormatUpdatePreferencesText(const UpdateStateSnapshot& snap) {
    const std::string prefix = "\xE5\xBD\x93\xE5\x89\x8D\xE7\x89\x88\xE6\x9C\xAC v" + snap.current_version + " \xE2\x80\x94 ";
    switch (snap.stage) {
        case UpdateStage::Checking:
            return prefix + "\xE6\xAD\xA3\xE5\x9C\xA8\xE6\xA3\x80\xE6\x9F\xA5\xE6\x9B\xB4\xE6\x96\xB0...";
        case UpdateStage::Available:
            return prefix + "\xE5\x8F\x91\xE7\x8E\xB0\xE6\x96\xB0\xE7\x89\x88\xE6\x9C\xAC v" + snap.target_version + "\xEF\xBC\x8C\xE5\x8F\xAF\xE6\x97\xA0\xE6\x84\x9F\xE5\x8D\x87\xE7\xBA\xA7";
        case UpdateStage::Downloading:
            return prefix + "\xE6\xAD\xA3\xE5\x9C\xA8\xE5\x90\x8E\xE5\x8F\xB0\xE4\xB8\x8B\xE8\xBD\xBD v" + snap.target_version +
                   (snap.progress_pct >= 0 ? (" (" + std::to_string(snap.progress_pct) + "%)") : "");
        case UpdateStage::ReadyToUpgrade:
            return prefix + "v" + snap.target_version + " \xE5\xB7\xB2\xE5\xB0\xB1\xE7\xBB\xAA\xEF\xBC\x8C\xE7\x82\xB9\xE5\x87\xBB\xE5\x8D\xB3\xE5\x8F\xAF\xE6\x97\xA0\xE6\x84\x9F\xE5\x8D\x87\xE7\xBA\xA7\xE5\xB9\xB6\xE9\x87\x8D\xE5\x90\xAF\xE6\x9C\x8D\xE5\x8A\xA1";
        case UpdateStage::Applying:
            return prefix + "\xE6\xAD\xA3\xE5\x9C\xA8\xE6\x97\xA0\xE6\x84\x9F\xE5\xBA\x94\xE7\x94\xA8\xE6\x9B\xB4\xE6\x96\xB0...";
        case UpdateStage::UpToDate:
            return prefix + "\xE5\xB7\xB2\xE6\x98\xAF\xE6\x9C\x80\xE6\x96\xB0\xE7\x89\x88\xE6\x9C\xAC";
        case UpdateStage::Error:
            return prefix + (snap.message.empty() ? "\xE6\xA3\x80\xE6\x9F\xA5\xE6\x9B\xB4\xE6\x96\xB0\xE5\xA4\xB1\xE8\xB4\xA5" : snap.message);
        case UpdateStage::Idle:
        default:
            return prefix + "\xE6\x94\xAF\xE6\x8C\x81\xE5\x90\x8E\xE5\x8F\xB0\xE6\xA3\x80\xE6\xB5\x8B\xE4\xB8\x8E\xE6\x97\xA0\xE6\x84\x9F\xE5\x8D\x87\xE7\xBA\xA7";
    }
}

std::string FormatUpdateButtonLabel(const UpdateStateSnapshot& snap) {
    switch (snap.stage) {
        case UpdateStage::Checking:
            return "\xE6\xA3\x80\xE6\x9F\xA5\xE4\xB8\xAD...";
        case UpdateStage::Available:
            return "\xE7\xAB\x8B\xE5\x8D\xB3\xE5\x8D\x87\xE7\xBA\xA7 v" + snap.target_version;
        case UpdateStage::Downloading:
            return "\xE4\xB8\x8B\xE8\xBD\xBD\xE4\xB8\xAD...";
        case UpdateStage::ReadyToUpgrade:
            return "\xE9\x87\x8D\xE5\x90\xAF\xE7\xAB\x8B\xE5\x8D\xB3\xE5\x8D\x87\xE7\xBA\xA7";
        case UpdateStage::Applying:
            return "\xE5\x8D\x87\xE7\xBA\xA7\xE4\xB8\xAD...";
        default:
            return "\xE6\xA3\x80\xE6\x9F\xA5\xE6\x9B\xB4\xE6\x96\xB0";
    }
}

} // namespace zhuo::win
