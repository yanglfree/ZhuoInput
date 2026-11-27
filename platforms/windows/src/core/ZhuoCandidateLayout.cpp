#include "ZhuoCandidateLayout.h"

#include <algorithm>
#include <cmath>

namespace zhuo::win {

namespace {

bool IsAllAsciiAlphaOrQuote(const std::string& s) {
    if (s.empty()) return false;
    for (unsigned char ch : s) {
        if (!((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '\'')) {
            return false;
        }
    }
    return true;
}

} // namespace

CandidatePalette GetCandidatePalette(CandidateThemePref theme, bool system_dark_mode) {
    switch (theme) {
        case CandidateThemePref::SogouBlue:
            return CandidatePalette{
                /*background*/ {250, 252, 255, 248},
                /*border*/ {41, 128, 242, 95},
                /*primary_text*/ {31, 38, 56, 255},
                /*secondary_text*/ {89, 115, 153, 255},
                /*index_text*/ {41, 128, 242, 255},
                /*highlight_fill*/ {41, 128, 242, 255},
                /*highlight_text*/ {255, 255, 255, 255},
                /*badge_background*/ {41, 128, 242, 30},
            };
        case CandidateThemePref::InkDark:
            return CandidatePalette{
                /*background*/ {28, 31, 38, 245},
                /*border*/ {255, 255, 255, 38},
                /*primary_text*/ {237, 242, 250, 255},
                /*secondary_text*/ {158, 168, 189, 255},
                /*index_text*/ {115, 184, 255, 255},
                /*highlight_fill*/ {56, 122, 235, 255},
                /*highlight_text*/ {255, 255, 255, 255},
                /*badge_background*/ {255, 255, 255, 26},
            };
        case CandidateThemePref::WarmPaper:
            return CandidatePalette{
                /*background*/ {250, 245, 232, 248},
                /*border*/ {158, 135, 102, 74},
                /*primary_text*/ {56, 46, 36, 255},
                /*secondary_text*/ {122, 107, 87, 255},
                /*index_text*/ {173, 97, 41, 255},
                /*highlight_fill*/ {194, 105, 46, 255},
                /*highlight_text*/ {255, 255, 255, 255},
                /*badge_background*/ {158, 135, 102, 36},
            };
        case CandidateThemePref::SystemVibrancy:
        default:
            if (system_dark_mode) {
                return CandidatePalette{
                    /*background*/ {34, 36, 42, 236},
                    /*border*/ {255, 255, 255, 40},
                    /*primary_text*/ {242, 244, 248, 255},
                    /*secondary_text*/ {168, 174, 186, 255},
                    /*index_text*/ {130, 180, 255, 255},
                    /*highlight_fill*/ {0, 120, 212, 255},
                    /*highlight_text*/ {255, 255, 255, 255},
                    /*badge_background*/ {255, 255, 255, 24},
                };
            }
            return CandidatePalette{
                /*background*/ {248, 249, 252, 238},
                /*border*/ {20, 24, 32, 36},
                /*primary_text*/ {24, 26, 32, 255},
                /*secondary_text*/ {100, 106, 118, 255},
                /*index_text*/ {92, 98, 112, 255},
                /*highlight_fill*/ {0, 103, 192, 255},
                /*highlight_text*/ {255, 255, 255, 255},
                /*badge_background*/ {20, 24, 32, 20},
            };
    }
}

float EstimateTextWidthDip(const std::string& utf8, float font_size, bool bold, bool monospace) {
    if (utf8.empty()) return 0.0f;
    float width = 0.0f;
    size_t i = 0;
    const float scale = bold ? 1.04f : 1.0f;
    while (i < utf8.size()) {
        const unsigned char b = static_cast<unsigned char>(utf8[i]);
        if (b < 0x80) {
            width += font_size * (monospace ? 0.62f : 0.56f) * scale;
            i += 1;
        } else if ((b & 0xE0) == 0xC0) {
            width += font_size * 0.75f * scale;
            i += 2;
        } else if ((b & 0xF0) == 0xE0) {
            width += font_size * 1.0f * scale;
            i += 3;
        } else {
            width += font_size * 1.05f * scale;
            i += 4;
        }
    }
    return std::ceil(width);
}

CandidateLayoutResult ComputeCandidateLayout(
    const KeyResultPayload& res,
    CandidateOrientationPref orientation,
    float font_size,
    const TextWidthMeasureFn& measure
) {
    const TextWidthMeasureFn measurer = measure ? measure : EstimateTextWidthDip;
    const float clamped_font = std::clamp(font_size, 12.0f, 22.0f);
    const float preedit_font = std::max(11.0f, clamped_font - 2.0f);
    const float index_font = std::max(11.0f, clamped_font - 3.0f);
    const float comment_font = std::max(10.0f, clamped_font - 4.0f);
    const float badge_font = 10.0f;

    const float pad_x = 10.0f;
    const float pad_y = 8.0f;
    const float item_pad_x = 7.0f;
    const float item_pad_y = 3.0f;
    const float item_inner_gap = 4.0f;

    CandidateLayoutResult layout;
    layout.corner_radius = 10.0f;
    layout.charset_badge_text = (res.charset_mode == 1) ? "\xE7\xB9\x81" : "\xE7\xAE\x80";
    layout.show_enter_english_badge = IsAllAsciiAlphaOrQuote(res.preedit_text);
    layout.show_pager = res.total_pages > 1;

    float cur_y = pad_y;
    float header_w = 0.0f;
    if (!res.preedit_text.empty()) {
        const float pre_w = measurer(res.preedit_text, preedit_font, true, true);
        const float pre_h = std::ceil(preedit_font * 1.35f);
        layout.preedit_rect = RectF{pad_x, cur_y, pre_w, pre_h};

        const std::u16string u16 = Utf8ToUtf16(res.preedit_text);
        const size_t caret_u16 = std::min<size_t>(res.preedit_caret_utf16, u16.size());
        const std::string prefix_utf8 = Utf16ToUtf8(u16.substr(0, caret_u16));
        layout.preedit_caret_x = pad_x + measurer(prefix_utf8, preedit_font, true, true);

        const float charset_w = measurer(layout.charset_badge_text, badge_font, true, false) + 10.0f;
        const float badge_h = 17.0f;
        float right_badges_w = charset_w;
        float enter_w = 0.0f;
        if (layout.show_enter_english_badge) {
            enter_w = measurer("Enter \xE8\x8B\xB1\xE6\x96\x87", badge_font, false, false) + 10.0f;
            right_badges_w += enter_w + 6.0f;
        }
        header_w = pre_w + 16.0f + right_badges_w;
        cur_y += pre_h + 5.0f;
    }

    const float row_h = std::ceil(clamped_font * 1.4f) + item_pad_y * 2.0f;
    const float pager_w = layout.show_pager ? 44.0f : 0.0f;

    float body_w = 0.0f;
    if (orientation == CandidateOrientationPref::Horizontal) {
        float cur_x = pad_x;
        for (uint32_t i = 0; i < static_cast<uint32_t>(res.candidates.size()); ++i) {
            const auto& c = res.candidates[i];
            const bool hi = (i == res.highlighted_index);
            const std::string idx_str = std::to_string(i + 1);
            const float idx_w = measurer(idx_str, index_font, true, false);
            const float txt_w = measurer(c.text, clamped_font, hi, false);
            const float cmt_w = c.comment.empty() ? 0.0f : measurer(c.comment, comment_font, false, false);

            float inner_w = idx_w + item_inner_gap + txt_w;
            if (cmt_w > 0.0f) inner_w += item_inner_gap + cmt_w;
            const float pill_w = inner_w + item_pad_x * 2.0f;

            CandidateItemLayout item;
            item.index_in_page = i;
            item.index_label = idx_str;
            item.text = c.text;
            item.comment = c.comment;
            item.highlighted = hi;
            item.pill_rect = RectF{cur_x, cur_y, pill_w, row_h};
            item.index_rect = RectF{cur_x + item_pad_x, cur_y + item_pad_y, idx_w, row_h - item_pad_y * 2.0f};
            item.text_rect = RectF{item.index_rect.x + idx_w + item_inner_gap, cur_y + item_pad_y, txt_w, row_h - item_pad_y * 2.0f};
            if (cmt_w > 0.0f) {
                item.comment_rect = RectF{item.text_rect.x + txt_w + item_inner_gap, cur_y + item_pad_y, cmt_w, row_h - item_pad_y * 2.0f};
            }
            layout.items.push_back(std::move(item));
            cur_x += pill_w + 6.0f;
        }
        if (!layout.items.empty()) cur_x -= 6.0f;
        if (layout.show_pager) {
            cur_x += 6.0f;
            layout.prev_page_rect = RectF{cur_x, cur_y, 20.0f, row_h};
            layout.next_page_rect = RectF{cur_x + 22.0f, cur_y, 20.0f, row_h};
            cur_x += pager_w;
        }
        body_w = cur_x - pad_x;
        cur_y += row_h;
    } else {
        float max_row_w = 180.0f;
        for (uint32_t i = 0; i < static_cast<uint32_t>(res.candidates.size()); ++i) {
            const auto& c = res.candidates[i];
            const bool hi = (i == res.highlighted_index);
            const std::string idx_str = std::to_string(i + 1);
            const float idx_w = measurer(idx_str, index_font, true, false);
            const float txt_w = measurer(c.text, clamped_font, hi, false);
            const float cmt_w = c.comment.empty() ? 0.0f : measurer(c.comment, comment_font, false, false);

            float inner_w = idx_w + item_inner_gap + txt_w;
            if (cmt_w > 0.0f) inner_w += item_inner_gap + cmt_w;
            const float pill_w = inner_w + item_pad_x * 2.0f;
            max_row_w = std::max(max_row_w, pill_w);

            CandidateItemLayout item;
            item.index_in_page = i;
            item.index_label = idx_str;
            item.text = c.text;
            item.comment = c.comment;
            item.highlighted = hi;
            item.pill_rect = RectF{pad_x, cur_y, pill_w, row_h};
            item.index_rect = RectF{pad_x + item_pad_x, cur_y + item_pad_y, idx_w, row_h - item_pad_y * 2.0f};
            item.text_rect = RectF{item.index_rect.x + idx_w + item_inner_gap, cur_y + item_pad_y, txt_w, row_h - item_pad_y * 2.0f};
            if (cmt_w > 0.0f) {
                item.comment_rect = RectF{item.text_rect.x + txt_w + item_inner_gap, cur_y + item_pad_y, cmt_w, row_h - item_pad_y * 2.0f};
            }
            layout.items.push_back(std::move(item));
            cur_y += row_h + 3.0f;
        }
        if (!layout.items.empty()) cur_y -= 3.0f;
        body_w = max_row_w;
        if (layout.show_pager) {
            cur_y += 4.0f;
            const float pager_h = 20.0f;
            layout.prev_page_rect = RectF{pad_x + body_w - pager_w, cur_y, 20.0f, pager_h};
            layout.next_page_rect = RectF{pad_x + body_w - 20.0f, cur_y, 20.0f, pager_h};
            cur_y += pager_h;
        }
    }

    const float content_w = std::max({header_w, body_w, 120.0f});
    layout.width = std::ceil(content_w + pad_x * 2.0f);
    layout.height = std::ceil(cur_y + pad_y);

    if (orientation == CandidateOrientationPref::Vertical) {
        for (auto& item : layout.items) {
            item.pill_rect.width = content_w;
        }
        if (layout.show_pager) {
            layout.prev_page_rect.x = pad_x + content_w - pager_w;
            layout.next_page_rect.x = pad_x + content_w - 20.0f;
        }
    }

    if (!res.preedit_text.empty()) {
        const float badge_h = 17.0f;
        const float charset_w = measurer(layout.charset_badge_text, badge_font, true, false) + 10.0f;
        const float badge_y = layout.preedit_rect.y + std::max(0.0f, (layout.preedit_rect.height - badge_h) * 0.5f);
        layout.charset_badge_rect = RectF{pad_x + content_w - charset_w, badge_y, charset_w, badge_h};
        if (layout.show_enter_english_badge) {
            const float enter_w = measurer("Enter \xE8\x8B\xB1\xE6\x96\x87", badge_font, false, false) + 10.0f;
            layout.enter_badge_rect = RectF{layout.charset_badge_rect.x - 6.0f - enter_w, badge_y, enter_w, badge_h};
        }
    }

    return layout;
}

LayoutHitTest HitTestCandidateLayout(const CandidateLayoutResult& layout, float dip_x, float dip_y) {
    if (layout.show_pager) {
        if (layout.prev_page_rect.Contains(dip_x, dip_y)) {
            return LayoutHitTest{LayoutHitType::PrevPage, 0};
        }
        if (layout.next_page_rect.Contains(dip_x, dip_y)) {
            return LayoutHitTest{LayoutHitType::NextPage, 0};
        }
    }
    for (const auto& item : layout.items) {
        if (item.pill_rect.Contains(dip_x, dip_y)) {
            return LayoutHitTest{LayoutHitType::Candidate, item.index_in_page};
        }
    }
    return LayoutHitTest{};
}

PixelRect ClampPopupToWorkArea(
    int32_t popup_width_px,
    int32_t popup_height_px,
    const CaretRectDto& caret_rect,
    const PixelRect& work_area,
    float dpi_scale
) {
    const float s = std::max(1.0f, dpi_scale);
    const int32_t gap = static_cast<int32_t>(std::lround(6.0f * s));
    const int32_t margin = static_cast<int32_t>(std::lround(8.0f * s));

    int32_t x = caret_rect.valid ? caret_rect.left : (work_area.left + margin);
    int32_t y = caret_rect.valid ? (caret_rect.bottom + gap) : (work_area.bottom - popup_height_px - margin);

    if (caret_rect.valid && y + popup_height_px > work_area.bottom) {
        y = caret_rect.top - popup_height_px - gap;
    }
    if (y + popup_height_px > work_area.bottom) {
        y = work_area.bottom - popup_height_px - 4;
    }
    if (y < work_area.top) {
        y = work_area.top + 4;
    }
    if (x + popup_width_px > work_area.right) {
        x = work_area.right - popup_width_px - margin;
    }
    if (x < work_area.left) {
        x = work_area.left + margin;
    }
    return PixelRect{x, y, x + popup_width_px, y + popup_height_px};
}

PixelRect ClampHudToWorkArea(
    int32_t hud_width_px,
    int32_t hud_height_px,
    const CaretRectDto& caret_rect,
    const PixelRect& work_area,
    float dpi_scale
) {
    const float s = std::max(1.0f, dpi_scale);
    const int32_t gap = static_cast<int32_t>(std::lround(8.0f * s));
    const int32_t margin = static_cast<int32_t>(std::lround(8.0f * s));

    int32_t x = caret_rect.valid ? (caret_rect.left + static_cast<int32_t>(std::lround(4.0f * s))) : ((work_area.left + work_area.right - hud_width_px) / 2);
    int32_t y = caret_rect.valid ? (caret_rect.top - hud_height_px - gap) : (work_area.bottom - hud_height_px - static_cast<int32_t>(std::lround(80.0f * s)));

    if (caret_rect.valid && y < work_area.top) {
        y = caret_rect.bottom + gap;
    }
    if (y + hud_height_px > work_area.bottom) {
        y = work_area.bottom - hud_height_px - margin;
    }
    if (x + hud_width_px > work_area.right) {
        x = work_area.right - hud_width_px - margin;
    }
    if (x < work_area.left + margin) {
        x = work_area.left + margin;
    }
    return PixelRect{x, y, x + hud_width_px, y + hud_height_px};
}

StatusBarLayoutResult ComputeStatusBarLayout(
    const StatusBarVisualState& state,
    const TextWidthMeasureFn& measure
) {
    const TextWidthMeasureFn measurer = measure ? measure : EstimateTextWidthDip;
    StatusBarLayoutResult result;
    result.height = 34.0f;
    result.corner_radius = 10.0f;

    constexpr float pad_x = 6.0f;
    constexpr float pad_y = 5.0f;
    constexpr float btn_h = 24.0f;
    constexpr float gap = 3.0f;

    float cur_x = pad_x;
    auto push_btn = [&](StatusBarButtonId id, const std::string& label, float min_w, float extra_pad, bool accent) {
        const float text_w = measurer(label, 12.0f, accent || id == StatusBarButtonId::BrandGrip, false);
        const float w = std::max(min_w, std::ceil(text_w + extra_pad));
        StatusBarButtonLayout btn;
        btn.id = id;
        btn.rect = RectF{cur_x, pad_y, w, btn_h};
        btn.label = label;
        btn.accent = accent;
        result.buttons.push_back(std::move(btn));
        cur_x += w + gap;
    };

    // "卓"
    push_btn(StatusBarButtonId::BrandGrip, "\xE5\x8D\x93", 26.0f, 10.0f, true);
    // "中" / "英"
    push_btn(StatusBarButtonId::InputMode, state.is_chinese ? "\xE4\xB8\xAD" : "\xE8\x8B\xB1", 26.0f, 10.0f, state.is_chinese);
    // "简" / "繁"
    push_btn(StatusBarButtonId::Charset, state.is_traditional ? "\xE7\xB9\x81" : "\xE7\xAE\x80", 26.0f, 10.0f, false);
    // "。," / ".,"
    push_btn(StatusBarButtonId::Punctuation, state.is_chinese_punct ? "\xE3\x80\x82\xEF\xBC\x8C" : ".,", 28.0f, 10.0f, false);
    if (state.screenshot_enabled) {
        // "截"
        push_btn(StatusBarButtonId::Screenshot, "\xE6\x88\xAA", 26.0f, 10.0f, false);
    }
    // "⚙"
    push_btn(StatusBarButtonId::Preferences, "\xE2\x9A\x99", 26.0f, 10.0f, false);

    if (state.show_update_pill && !state.update_label.empty()) {
        cur_x += 2.0f;
        push_btn(StatusBarButtonId::UpdateAction, state.update_label, 58.0f, 14.0f, true);
    }

    if (!result.buttons.empty()) {
        cur_x -= gap;
    }
    result.width = std::ceil(cur_x + pad_x);
    return result;
}

StatusBarButtonId HitTestStatusBarLayout(
    const StatusBarLayoutResult& layout,
    float dip_x,
    float dip_y
) {
    for (const auto& btn : layout.buttons) {
        if (btn.rect.Contains(dip_x, dip_y)) {
            return btn.id;
        }
    }
    return StatusBarButtonId::None;
}

PixelRect ClampStatusBarToWorkArea(
    int32_t bar_width_px,
    int32_t bar_height_px,
    int32_t saved_x,
    int32_t saved_y,
    const PixelRect& work_area,
    float dpi_scale
) {
    const float s = std::max(1.0f, dpi_scale);
    const int32_t margin_x = static_cast<int32_t>(std::lround(24.0f * s));
    const int32_t margin_y = static_cast<int32_t>(std::lround(18.0f * s));
    const int32_t edge = static_cast<int32_t>(std::lround(6.0f * s));

    int32_t x = saved_x;
    int32_t y = saved_y;
    const bool has_saved = (saved_x >= 0 && saved_y >= 0);
    if (!has_saved) {
        x = work_area.right - bar_width_px - margin_x;
        y = work_area.bottom - bar_height_px - margin_y;
    }

    if (x + bar_width_px > work_area.right - edge) {
        x = work_area.right - bar_width_px - edge;
    }
    if (x < work_area.left + edge) {
        x = work_area.left + edge;
    }
    if (y + bar_height_px > work_area.bottom - edge) {
        y = work_area.bottom - bar_height_px - edge;
    }
    if (y < work_area.top + edge) {
        y = work_area.top + edge;
    }
    return PixelRect{x, y, x + bar_width_px, y + bar_height_px};
}

} // namespace zhuo::win
