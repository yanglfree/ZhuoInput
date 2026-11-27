#pragma once

#include <cstdint>
#include <string>

#ifndef ZHUO_APP_VERSION_STR
#define ZHUO_APP_VERSION_STR "0.2.0"
#endif

namespace zhuo::win {

inline constexpr const char* ZHUO_WIN_VERSION_STR = ZHUO_APP_VERSION_STR;
inline constexpr const char* ZHUO_DEFAULT_MANIFEST_URL = "https://zhuoinput.youdroid.top/releases.json";
inline constexpr const char* ZHUO_FALLBACK_MANIFEST_URL = "https://ime.youdroid.top/releases.json";

struct SemVer {
    int major = 0;
    int minor = 0;
    int patch = 0;
    std::string prerelease;
    bool valid = false;
};

enum class UpdateStage : uint8_t {
    Idle = 0,
    Checking = 1,
    Available = 2,
    Downloading = 3,
    ReadyToUpgrade = 4,
    Applying = 5,
    UpToDate = 6,
    Error = 7,
};

struct UpdateManifestAsset {
    std::string version;
    std::string filename;
    std::string download_url;
    std::string sha256;
    uint64_t size_bytes = 0;
    std::string notes;
};

struct UpdateStateSnapshot {
    UpdateStage stage = UpdateStage::Idle;
    std::string current_version = ZHUO_WIN_VERSION_STR;
    std::string target_version;
    std::string filename;
    std::string download_url;
    std::string sha256;
    std::string notes;
    std::string staged_installer_path;
    std::string message;
    uint64_t downloaded_bytes = 0;
    uint64_t total_bytes = 0;
    int32_t progress_pct = -1;
};

SemVer ParseSemVer(const std::string& raw);
int CompareSemVer(const SemVer& a, const SemVer& b);
bool IsRemoteVersionNewer(const std::string& current_ver, const std::string& remote_ver);

std::string NormalizeSha256Hex(const std::string& raw);
std::string ResolveManifestAssetUrl(const std::string& base_manifest_url, const std::string& raw_url);
bool IsAllowedUpdateDownloadUrl(const std::string& url);

bool ParseReleaseManifestJson(
    const std::string& json,
    const std::string& win_arch,
    const std::string& base_manifest_url,
    UpdateManifestAsset& out_asset,
    std::string* out_error = nullptr
);

std::string FormatUpdateStatusBarPill(const UpdateStateSnapshot& snap);
std::string FormatUpdatePreferencesText(const UpdateStateSnapshot& snap);
std::string FormatUpdateButtonLabel(const UpdateStateSnapshot& snap);

} // namespace zhuo::win
