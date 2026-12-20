#pragma once

#include <cstdint>
#include <string>
#include <vector>

#ifndef ZHUO_APP_VERSION_STR
#define ZHUO_APP_VERSION_STR "0.2.1"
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

struct UpdateDialogRectF {
    float x = 0.0f;
    float y = 0.0f;
    float width = 0.0f;
    float height = 0.0f;

    bool Contains(float px, float py) const {
        return px >= x && px <= (x + width) && py >= y && py <= (y + height);
    }
};

enum class UpdateDialogHitType : uint8_t {
    None = 0,
    Close = 1,
    PrimaryAction = 2,
    SecondaryAction = 3,
    HeaderDrag = 4,
};

struct UpdateDialogLayout {
    float width = 440.0f;
    float height = 356.0f;
    float corner_radius = 12.0f;
    float header_height = 126.0f;

    UpdateDialogRectF close_btn_rect{};
    UpdateDialogRectF brand_badge_rect{};
    UpdateDialogRectF brand_title_rect{};
    UpdateDialogRectF headline_rect{};
    UpdateDialogRectF subtitle_rect{};

    UpdateDialogRectF notes_heading_rect{};
    UpdateDialogRectF notes_viewport_rect{};
    std::string headline_text;
    std::string subtitle_text;
    std::vector<std::string> bullet_lines;

    bool show_progress = false;
    float progress_fraction = 0.0f; // -1.0f for indeterminate
    UpdateDialogRectF progress_track_rect{};
    std::string progress_caption;
    UpdateDialogRectF progress_caption_rect{};

    bool show_primary_btn = false;
    std::string primary_btn_label;
    UpdateDialogRectF primary_btn_rect{};

    bool show_secondary_btn = false;
    std::string secondary_btn_label;
    UpdateDialogRectF secondary_btn_rect{};

    std::string error_text;
    UpdateDialogRectF error_rect{};
};

std::vector<std::string> ParseUpdateReleaseNotes(const std::string& raw_notes, const std::string& target_version);
std::string FormatUpdateSizeText(uint64_t total_bytes);
UpdateDialogLayout ComputeUpdateDialogLayout(const UpdateStateSnapshot& snap);
UpdateDialogHitType HitTestUpdateDialog(const UpdateDialogLayout& layout, float dip_x, float dip_y);

} // namespace zhuo::win
