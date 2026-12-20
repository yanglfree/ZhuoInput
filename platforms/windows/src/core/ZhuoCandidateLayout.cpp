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
    const float pager_w = layout.show_pager ? 64.0f : 0.0f;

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
            layout.expand_btn_rect = RectF{cur_x + 44.0f, cur_y, 20.0f, row_h};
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
            layout.next_page_rect = RectF{pad_x + body_w - 42.0f, cur_y, 20.0f, pager_h};
            layout.expand_btn_rect = RectF{pad_x + body_w - 20.0f, cur_y, 20.0f, pager_h};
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
            layout.next_page_rect.x = pad_x + content_w - 42.0f;
            layout.expand_btn_rect.x = pad_x + content_w - 20.0f;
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
        if (layout.expand_btn_rect.Contains(dip_x, dip_y)) {
            return LayoutHitTest{LayoutHitType::ExpandToggle, 0};
        }
    }
    for (const auto& item : layout.items) {
        if (item.pill_rect.Contains(dip_x, dip_y)) {
            return LayoutHitTest{LayoutHitType::Candidate, item.index_in_page};
        }
    }
    return LayoutHitTest{};
}

size_t Utf8CodepointCount(const std::string& utf8) {
    size_t count = 0;
    for (unsigned char ch : utf8) {
        if ((ch & 0xC0u) != 0x80u) {
            ++count;
        }
    }
    return count;
}

namespace {

bool IsSingleCharGridCandidate(const ExpandedCandidateItem& item) {
    return Utf8CodepointCount(item.text) == 1 && item.comment != "\xE8\x8B\xB1\xE6\x96\x87";
}

} // namespace

size_t CountSingleCharCandidates(const std::vector<ExpandedCandidateItem>& all) {
    size_t count = 0;
    for (const auto& item : all) {
        if (IsSingleCharGridCandidate(item)) {
            ++count;
        }
    }
    return count;
}

std::vector<ExpandedCandidateItem> FilterExpandedCandidates(
    const std::vector<ExpandedCandidateItem>& all,
    CandidateGridFilter filter
) {
    if (filter == CandidateGridFilter::All) {
        return all;
    }
    std::vector<ExpandedCandidateItem> singles;
    singles.reserve(all.size());
    for (const auto& item : all) {
        if (IsSingleCharGridCandidate(item)) {
            singles.push_back(item);
        }
    }
    return singles.empty() ? all : singles;
}

ExpandedGridLayoutResult ComputeExpandedGridLayout(
    const KeyResultPayload& res,
    const ExpandedGridState& state,
    float font_size,
    const TextWidthMeasureFn& measure
) {
    const TextWidthMeasureFn measurer = measure ? measure : EstimateTextWidthDip;
    const float clamped_font = std::clamp(font_size, 12.0f, 22.0f);
    const float preedit_font = std::max(11.0f, clamped_font - 2.0f);
    const float index_font = std::max(10.0f, clamped_font - 4.0f);
    const float pill_font = 10.0f;

    const float pad_x = 10.0f;
    const float pad_y = 8.0f;
    const float cell_gap = 4.0f;

    ExpandedGridLayoutResult layout;
    layout.corner_radius = 10.0f;
    layout.columns = std::clamp(state.columns, 5, 9);
    layout.charset_badge_text = (res.charset_mode == 1) ? "\xE7\xB9\x81" : "\xE7\xAE\x80";

    const std::vector<ExpandedCandidateItem> items = FilterExpandedCandidates(state.all_candidates, state.filter);
    const size_t all_count = state.all_candidates.size();
    const size_t single_count = CountSingleCharCandidates(state.all_candidates);
    layout.show_filter_tabs = (single_count > 0 && single_count < all_count);

    float cur_y = pad_y;
    const float pre_w = res.preedit_text.empty() ? 0.0f : measurer(res.preedit_text, preedit_font, true, true);
    const float pre_h = std::ceil(preedit_font * 1.35f);
    layout.preedit_rect = RectF{pad_x, cur_y, pre_w, pre_h};
    if (!res.preedit_text.empty()) {
        const std::u16string u16 = Utf8ToUtf16(res.preedit_text);
        const size_t caret_u16 = std::min<size_t>(res.preedit_caret_utf16, u16.size());
        const std::string prefix_utf8 = Utf16ToUtf8(u16.substr(0, caret_u16));
        layout.preedit_caret_x = pad_x + measurer(prefix_utf8, preedit_font, true, true);
    }

    if (layout.show_filter_tabs) {
        layout.filter_all_label = "\xE5\x85\xA8\xE9\x83\xA8 " + std::to_string(all_count);
        layout.filter_single_label = "\xE5\x8D\x95\xE5\xAD\x97 " + std::to_string(single_count);
    } else {
        layout.count_badge_label = "\xE5\x85\xB1 " + std::to_string(all_count) + " \xE9\xA1\xB9";
    }

    const float filter_all_w = layout.show_filter_tabs ? (measurer(layout.filter_all_label, pill_font, state.filter == CandidateGridFilter::All, false) + 12.0f) : 0.0f;
    const float filter_single_w = layout.show_filter_tabs ? (measurer(layout.filter_single_label, pill_font, state.filter == CandidateGridFilter::SingleChar, false) + 12.0f) : 0.0f;
    const float count_badge_w = layout.show_filter_tabs ? 0.0f : (measurer(layout.count_badge_label, pill_font, false, false) + 10.0f);
    const float charset_w = measurer(layout.charset_badge_text, pill_font, true, false) + 10.0f;
    const float collapse_w = 22.0f;

    float header_right_w = charset_w + 6.0f + collapse_w;
    if (layout.show_filter_tabs) {
        header_right_w += filter_all_w + 6.0f + filter_single_w + 6.0f;
    } else {
        header_right_w += count_badge_w + 6.0f;
    }
    const float header_w = pre_w + 16.0f + header_right_w;
    cur_y += pre_h + 6.0f;

    bool all_single_codepoint = !items.empty();
    for (const auto& it : items) {
        if (Utf8CodepointCount(it.text) != 1) {
            all_single_codepoint = false;
            break;
        }
    }
    const bool single_mode = (state.filter == CandidateGridFilter::SingleChar) || all_single_codepoint;
    const float cell_w = single_mode ? std::max(46.0f, clamped_font * 2.8f) : std::max(68.0f, clamped_font * 4.2f);
    const float row_h = std::max(30.0f, clamped_font + 14.0f);

    const int32_t cols = layout.columns;
    const int32_t item_count = static_cast<int32_t>(items.size());
    const int32_t row_count = item_count == 0 ? 0 : (item_count + cols - 1) / cols;
    const int32_t hi = item_count == 0 ? 0 : std::clamp(state.highlighted_display_index, 0, item_count - 1);
    const int32_t active_row = item_count == 0 ? 0 : (hi / cols);
    const int32_t visible_rows = std::min(std::max(row_count, 1), 5);
    const int32_t max_scroll = std::max(0, row_count - visible_rows);
    const int32_t scroll_row = std::clamp(state.scroll_row_offset, 0, max_scroll);

    layout.total_rows = row_count;
    layout.visible_rows = visible_rows;
    layout.scroll_row_offset = scroll_row;
    layout.show_scrollbar = (row_count > visible_rows);

    const float grid_w = static_cast<float>(cols) * cell_w + static_cast<float>(cols - 1) * cell_gap;
    const float scrollbar_area_w = 10.0f;
    const float scroll_h = static_cast<float>(visible_rows) * (row_h + cell_gap) + 4.0f;
    layout.viewport_rect = RectF{pad_x, cur_y, grid_w + scrollbar_area_w, scroll_h};

    if (layout.show_scrollbar) {
        const float track_x = pad_x + grid_w + 4.0f;
        const float track_y = cur_y + 2.0f;
        const float track_h = std::max(12.0f, scroll_h - 4.0f);
        layout.scrollbar_track_rect = RectF{track_x, track_y, 5.0f, track_h};
        const float thumb_h = std::max(18.0f, track_h * (static_cast<float>(visible_rows) / static_cast<float>(row_count)));
        const float thumb_travel = std::max(0.0f, track_h - thumb_h);
        const float thumb_y = max_scroll > 0
            ? track_y + thumb_travel * (static_cast<float>(scroll_row) / static_cast<float>(max_scroll))
            : track_y;
        layout.scrollbar_thumb_rect = RectF{track_x, thumb_y, 5.0f, thumb_h};
    }

    for (int32_t idx = 0; idx < item_count; ++idx) {
        const int32_t r = idx / cols;
        const int32_t c = idx % cols;
        const float cy = cur_y + 2.0f + static_cast<float>(r - scroll_row) * (row_h + cell_gap);
        const float cx = pad_x + static_cast<float>(c) * (cell_w + cell_gap);

        ExpandedGridCellLayout cell;
        cell.display_index = static_cast<uint32_t>(idx);
        cell.global_index = items[idx].global_index;
        cell.row = r;
        cell.col = c;
        cell.rect = RectF{cx, cy, cell_w, row_h};
        cell.active_row = (r == active_row);
        cell.highlighted = (idx == hi);
        cell.text = items[idx].text;

        const float txt_w = std::min(cell_w - 8.0f, measurer(cell.text, clamped_font, cell.highlighted, false));
        if (cell.active_row) {
            cell.index_label = std::to_string(c + 1);
            const float idx_w = measurer(cell.index_label, index_font, true, false);
            const float inner_gap = 4.5f;
            const float total_inner = idx_w + inner_gap + txt_w;
            const float start_x = cx + std::max(4.0f, (cell_w - total_inner) * 0.5f);
            cell.index_rect = RectF{start_x, cy, idx_w, row_h};
            cell.text_rect = RectF{start_x + idx_w + inner_gap, cy, std::max(8.0f, cx + cell_w - (start_x + idx_w + inner_gap) - 4.0f), row_h};
        } else {
            cell.text_rect = RectF{cx + 4.0f, cy, cell_w - 8.0f, row_h};
        }
        layout.cells.push_back(std::move(cell));
    }

    cur_y += scroll_h + 6.0f;

    layout.footer_hint_text =
        "\xE2\x86\x91\xE2\x86\x93\xE2\x86\x90\xE2\x86\x92 \xE5\xAF\xBC\xE8\x88\xAA \xC2\xB7 1-" +
        std::to_string(cols) +
        " \xE9\x80\x89\xE9\xAB\x98\xE4\xBA\xAE\xE8\xA1\x8C \xC2\xB7 -/= \xE7\xBF\xBB\xE5\xB1\x8F \xC2\xB7 Tab \xE5\x8D\x95\xE5\xAD\x97 \xC2\xB7 Esc \xE6\x94\xB6\xE8\xB5\xB7";
    layout.footer_count_text = item_count > 0 ? (std::to_string(hi + 1) + "/" + std::to_string(item_count)) : "0/0";

    const float hint_w = measurer(layout.footer_hint_text, 10.0f, false, false);
    const float count_w = measurer(layout.footer_count_text, 10.0f, true, true);
    const float footer_w = hint_w + 10.0f + count_w;

    const float content_w = std::max({header_w, layout.viewport_rect.width, footer_w});
    layout.width = std::ceil(content_w + pad_x * 2.0f);
    layout.viewport_rect.width = content_w;
    if (layout.show_scrollbar) {
        layout.scrollbar_track_rect.x = pad_x + content_w - 5.0f;
        layout.scrollbar_thumb_rect.x = layout.scrollbar_track_rect.x;
    }

    const float header_y = pad_y;
    const float pill_h = 18.0f;
    const float pill_y = header_y + std::max(0.0f, (pre_h - pill_h) * 0.5f);
    float rx = pad_x + content_w;

    rx -= collapse_w;
    layout.collapse_btn_rect = RectF{rx, pill_y, collapse_w, pill_h};
    rx -= 6.0f + charset_w;
    layout.charset_badge_rect = RectF{rx, pill_y, charset_w, pill_h};
    if (layout.show_filter_tabs) {
        rx -= 6.0f + filter_single_w;
        layout.filter_single_rect = RectF{rx, pill_y, filter_single_w, pill_h};
        rx -= 6.0f + filter_all_w;
        layout.filter_all_rect = RectF{rx, pill_y, filter_all_w, pill_h};
    } else {
        rx -= 6.0f + count_badge_w;
        layout.count_badge_rect = RectF{rx, pill_y, count_badge_w, pill_h};
    }

    const float footer_h = 16.0f;
    layout.footer_hint_rect = RectF{pad_x, cur_y, hint_w, footer_h};
    layout.footer_count_rect = RectF{pad_x + content_w - count_w, cur_y, count_w, footer_h};
    cur_y += footer_h;

    layout.height = std::ceil(cur_y + pad_y);
    return layout;
}

ExpandedGridHitTest HitTestExpandedGridLayout(
    const ExpandedGridLayoutResult& layout,
    float dip_x,
    float dip_y
) {
    if (layout.collapse_btn_rect.Contains(dip_x, dip_y)) {
        return ExpandedGridHitTest{ExpandedGridHitType::Collapse, 0, 0, 0};
    }
    if (layout.show_filter_tabs) {
        if (layout.filter_all_rect.Contains(dip_x, dip_y)) {
            return ExpandedGridHitTest{ExpandedGridHitType::FilterAll, 0, 0, 0};
        }
        if (layout.filter_single_rect.Contains(dip_x, dip_y)) {
            return ExpandedGridHitTest{ExpandedGridHitType::FilterSingle, 0, 0, 0};
        }
    }
    if (layout.show_scrollbar) {
        RectF hit_track = layout.scrollbar_track_rect;
        hit_track.x -= 3.0f;
        hit_track.width += 6.0f;
        if (hit_track.Contains(dip_x, dip_y)) {
            const float rel = std::clamp((dip_y - layout.scrollbar_track_rect.y) / std::max(1.0f, layout.scrollbar_track_rect.height), 0.0f, 1.0f);
            const int32_t max_scroll = std::max(0, layout.total_rows - layout.visible_rows);
            const int32_t target = static_cast<int32_t>(std::lround(rel * static_cast<float>(max_scroll)));
            return ExpandedGridHitTest{ExpandedGridHitType::ScrollbarTrack, 0, 0, target};
        }
    }
    if (layout.viewport_rect.Contains(dip_x, dip_y)) {
        for (const auto& cell : layout.cells) {
            if (cell.rect.Contains(dip_x, dip_y)) {
                return ExpandedGridHitTest{ExpandedGridHitType::Cell, cell.display_index, cell.global_index, 0};
            }
        }
    }
    return ExpandedGridHitTest{};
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
