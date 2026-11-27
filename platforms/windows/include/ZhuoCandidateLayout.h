#pragma once

#include "ZhuoBrokerProtocol.h"
#include "ZhuoWinConfig.h"

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace zhuo::win {

struct ColorRgba {
    uint8_t r = 0;
    uint8_t g = 0;
    uint8_t b = 0;
    uint8_t a = 255;
};

struct CandidatePalette {
    ColorRgba background;
    ColorRgba border;
    ColorRgba primary_text;
    ColorRgba secondary_text;
    ColorRgba index_text;
    ColorRgba highlight_fill;
    ColorRgba highlight_text;
    ColorRgba badge_background;
};

struct RectF {
    float x = 0.0f;
    float y = 0.0f;
    float width = 0.0f;
    float height = 0.0f;

    bool Contains(float px, float py) const {
        return px >= x && px <= (x + width) && py >= y && py <= (y + height);
    }
};

struct PixelRect {
    int32_t left = 0;
    int32_t top = 0;
    int32_t right = 0;
    int32_t bottom = 0;

    int32_t Width() const { return right - left; }
    int32_t Height() const { return bottom - top; }
};

struct CandidateItemLayout {
    uint32_t index_in_page = 0;
    RectF pill_rect{};
    RectF index_rect{};
    RectF text_rect{};
    RectF comment_rect{};
    std::string index_label;
    std::string text;
    std::string comment;
    bool highlighted = false;
};

struct CandidateLayoutResult {
    float width = 0.0f;
    float height = 0.0f;
    float corner_radius = 10.0f;
    RectF preedit_rect{};
    float preedit_caret_x = 0.0f;
    bool show_enter_english_badge = false;
    RectF enter_badge_rect{};
    RectF charset_badge_rect{};
    std::string charset_badge_text;
    std::vector<CandidateItemLayout> items;
    bool show_pager = false;
    RectF prev_page_rect{};
    RectF next_page_rect{};
};

enum class LayoutHitType : uint8_t {
    None = 0,
    Candidate = 1,
    PrevPage = 2,
    NextPage = 3,
};

struct LayoutHitTest {
    LayoutHitType type = LayoutHitType::None;
    uint32_t candidate_index = 0;
};

using TextWidthMeasureFn = std::function<float(const std::string& utf8, float font_size, bool bold, bool monospace)>;

CandidatePalette GetCandidatePalette(CandidateThemePref theme, bool system_dark_mode);

float EstimateTextWidthDip(const std::string& utf8, float font_size, bool bold, bool monospace);

CandidateLayoutResult ComputeCandidateLayout(
    const KeyResultPayload& res,
    CandidateOrientationPref orientation,
    float font_size,
    const TextWidthMeasureFn& measure = nullptr
);

LayoutHitTest HitTestCandidateLayout(const CandidateLayoutResult& layout, float dip_x, float dip_y);

PixelRect ClampPopupToWorkArea(
    int32_t popup_width_px,
    int32_t popup_height_px,
    const CaretRectDto& caret_rect,
    const PixelRect& work_area,
    float dpi_scale
);

PixelRect ClampHudToWorkArea(
    int32_t hud_width_px,
    int32_t hud_height_px,
    const CaretRectDto& caret_rect,
    const PixelRect& work_area,
    float dpi_scale
);

enum class StatusBarButtonId : uint8_t {
    None = 0,
    BrandGrip = 1,
    InputMode = 2,
    Charset = 3,
    Punctuation = 4,
    Screenshot = 5,
    Preferences = 6,
    UpdateAction = 7,
};

struct StatusBarVisualState {
    bool is_chinese = true;
    bool is_traditional = false;
    bool is_chinese_punct = true;
    bool screenshot_enabled = true;
    bool show_update_pill = false;
    bool update_ready = false;
    int32_t update_progress_pct = -1;
    std::string update_label;
};

struct StatusBarButtonLayout {
    StatusBarButtonId id = StatusBarButtonId::None;
    RectF rect{};
    std::string label;
    bool accent = false;
};

struct StatusBarLayoutResult {
    float width = 0.0f;
    float height = 34.0f;
    float corner_radius = 10.0f;
    std::vector<StatusBarButtonLayout> buttons;
};

StatusBarLayoutResult ComputeStatusBarLayout(
    const StatusBarVisualState& state,
    const TextWidthMeasureFn& measure = nullptr
);

StatusBarButtonId HitTestStatusBarLayout(
    const StatusBarLayoutResult& layout,
    float dip_x,
    float dip_y
);

PixelRect ClampStatusBarToWorkArea(
    int32_t bar_width_px,
    int32_t bar_height_px,
    int32_t saved_x,
    int32_t saved_y,
    const PixelRect& work_area,
    float dpi_scale
);

} // namespace zhuo::win
