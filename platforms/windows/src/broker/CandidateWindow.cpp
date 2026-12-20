#include "CandidateWindow.h"

#include <dwmapi.h>

#include <algorithm>
#include <cmath>

#ifndef DWMWA_TRANSITIONS_FORCEDISABLED
#define DWMWA_TRANSITIONS_FORCEDISABLED 3
#endif
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_DONOTROUND
#define DWMWCP_DONOTROUND 1
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_COLOR_NONE
#define DWMWA_COLOR_NONE 0xFFFFFFFEu
#endif

namespace zhuo::win {

namespace {

constexpr float kShadowPadLeft = 8.0f;
constexpr float kShadowPadTop = 6.0f;
constexpr float kShadowPadRight = 8.0f;
constexpr float kShadowPadBottom = 10.0f;

D2D1_COLOR_F ToD2DColor(ColorRgba c) {
    return D2D1::ColorF(c.r / 255.0f, c.g / 255.0f, c.b / 255.0f, c.a / 255.0f);
}

float MeasureDWriteTextDip(IDWriteFactory* dwrite, const std::string& utf8, float font_size, bool bold, bool monospace) {
    if (!dwrite || utf8.empty()) {
        return EstimateTextWidthDip(utf8, font_size, bold, monospace);
    }
    const std::wstring w = Utf8ToWide(utf8);
    if (w.empty()) return 0.0f;

    const wchar_t* family = monospace ? L"Consolas" : L"Microsoft YaHei UI";
    IDWriteTextFormat* fmt = nullptr;
    if (FAILED(dwrite->CreateTextFormat(
            family,
            nullptr,
            bold ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_REGULAR,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            font_size,
            L"zh-CN",
            &fmt)) || !fmt) {
        return EstimateTextWidthDip(utf8, font_size, bold, monospace);
    }

    IDWriteTextLayout* layout = nullptr;
    float width = EstimateTextWidthDip(utf8, font_size, bold, monospace);
    if (SUCCEEDED(dwrite->CreateTextLayout(w.c_str(), static_cast<UINT32>(w.size()), fmt, 2000.0f, 100.0f, &layout)) && layout) {
        DWRITE_TEXT_METRICS metrics{};
        if (SUCCEEDED(layout->GetMetrics(&metrics))) {
            width = std::ceil(metrics.widthIncludingTrailingWhitespace);
        }
        layout->Release();
    }
    fmt->Release();
    return width;
}

void DrawDWriteString(
    ID2D1RenderTarget* rt,
    IDWriteFactory* dwrite,
    const std::string& utf8,
    RectF rect,
    float font_size,
    bool bold,
    bool monospace,
    ColorRgba color,
    DWRITE_TEXT_ALIGNMENT align = DWRITE_TEXT_ALIGNMENT_LEADING,
    bool fit_width = false
) {
    if (!rt || !dwrite || utf8.empty()) return;
    const std::wstring w = Utf8ToWide(utf8);
    if (w.empty()) return;

    float effective_size = font_size;
    if (fit_width && rect.width > 4.0f) {
        const float measured = MeasureDWriteTextDip(dwrite, utf8, font_size, bold, monospace);
        if (measured > rect.width) {
            effective_size = std::max(font_size * 0.75f, font_size * (rect.width / measured));
        }
    }

    const wchar_t* family = monospace ? L"Consolas" : L"Microsoft YaHei UI";
    IDWriteTextFormat* fmt = nullptr;
    if (FAILED(dwrite->CreateTextFormat(
            family,
            nullptr,
            bold ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_REGULAR,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            effective_size,
            L"zh-CN",
            &fmt)) || !fmt) {
        return;
    }
    fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    fmt->SetTextAlignment(align);
    fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    if (fit_width) {
        DWRITE_TRIMMING trim{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
        IDWriteInlineObject* ellipsis = nullptr;
        if (SUCCEEDED(dwrite->CreateEllipsisTrimmingSign(fmt, &ellipsis)) && ellipsis) {
            fmt->SetTrimming(&trim, ellipsis);
            ellipsis->Release();
        }
    }

    ID2D1SolidColorBrush* brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(color), &brush)) && brush) {
        const D2D1_RECT_F d2d_rect = D2D1::RectF(rect.x, rect.y, rect.x + rect.width + (fit_width ? 0.0f : 2.0f), rect.y + rect.height);
        rt->DrawTextW(w.c_str(), static_cast<UINT32>(w.size()), fmt, d2d_rect, brush);
        brush->Release();
    }
    fmt->Release();
}

enum class ChevronDir { Left, Right, Down, Up };

void DrawVectorChevron(ID2D1RenderTarget* rt, RectF r, ChevronDir dir, ColorRgba color) {
    if (!rt) return;
    ID2D1Factory* factory = nullptr;
    rt->GetFactory(&factory);
    ID2D1StrokeStyle* stroke_style = nullptr;
    if (factory) {
        D2D1_STROKE_STYLE_PROPERTIES props = D2D1::StrokeStyleProperties(
            D2D1_CAP_STYLE_ROUND,
            D2D1_CAP_STYLE_ROUND,
            D2D1_CAP_STYLE_ROUND,
            D2D1_LINE_JOIN_ROUND
        );
        factory->CreateStrokeStyle(&props, nullptr, 0, &stroke_style);
        factory->Release();
    }

    ID2D1SolidColorBrush* brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(color), &brush)) && brush) {
        const float cx = r.x + r.width * 0.5f;
        const float cy = r.y + r.height * 0.5f;
        const float arm = 3.2f;
        D2D1_POINT_2F p0{}, p1{}, p2{};
        switch (dir) {
            case ChevronDir::Left:
                p0 = D2D1::Point2F(cx + 1.5f, cy - arm);
                p1 = D2D1::Point2F(cx - 1.8f, cy);
                p2 = D2D1::Point2F(cx + 1.5f, cy + arm);
                break;
            case ChevronDir::Right:
                p0 = D2D1::Point2F(cx - 1.5f, cy - arm);
                p1 = D2D1::Point2F(cx + 1.8f, cy);
                p2 = D2D1::Point2F(cx - 1.5f, cy + arm);
                break;
            case ChevronDir::Down:
                p0 = D2D1::Point2F(cx - arm, cy - 1.5f);
                p1 = D2D1::Point2F(cx, cy + 1.8f);
                p2 = D2D1::Point2F(cx + arm, cy - 1.5f);
                break;
            case ChevronDir::Up:
                p0 = D2D1::Point2F(cx - arm, cy + 1.5f);
                p1 = D2D1::Point2F(cx, cy - 1.8f);
                p2 = D2D1::Point2F(cx + arm, cy + 1.5f);
                break;
        }
        rt->DrawLine(p0, p1, brush, 1.6f, stroke_style);
        rt->DrawLine(p1, p2, brush, 1.6f, stroke_style);
        brush->Release();
    }
    if (stroke_style) stroke_style->Release();
}

} // namespace

bool IsWindowsSystemDarkMode() {
    DWORD val = 1;
    DWORD sz = sizeof(val);
    if (RegGetValueW(
            HKEY_CURRENT_USER,
            L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
            L"AppsUseLightTheme",
            RRF_RT_REG_DWORD,
            nullptr,
            &val,
            &sz) == ERROR_SUCCESS) {
        return val == 0;
    }
    return false;
}

CandidateWindow::~CandidateWindow() {
    Destroy();
}

bool CandidateWindow::Create(HINSTANCE hInstance, SelectCallback on_select, StepPageCallback on_step) {
    Callbacks cb;
    cb.on_select = std::move(on_select);
    cb.on_step = std::move(on_step);
    return Create(hInstance, std::move(cb));
}

bool CandidateWindow::Create(HINSTANCE hInstance, Callbacks callbacks) {
    callbacks_ = std::move(callbacks);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = &CandidateWindow::WndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = L"ZhuoCandidatePopupWnd";
    RegisterClassExW(&wc);

    hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
        wc.lpszClassName,
        L"",
        WS_POPUP,
        0,
        0,
        320,
        48,
        nullptr,
        nullptr,
        hInstance,
        this
    );
    if (!hwnd_) return false;

    const DWORD corner = DWMWCP_DONOTROUND;
    DwmSetWindowAttribute(hwnd_, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
    const DWORD no_border = DWMWA_COLOR_NONE;
    DwmSetWindowAttribute(hwnd_, DWMWA_BORDER_COLOR, &no_border, sizeof(no_border));
    const BOOL disable_transitions = TRUE;
    DwmSetWindowAttribute(hwnd_, DWMWA_TRANSITIONS_FORCEDISABLED, &disable_transitions, sizeof(disable_transitions));
    EnsureD2D();
    return true;
}

void CandidateWindow::Destroy() {
    if (dc_target_) {
        dc_target_->Release();
        dc_target_ = nullptr;
    }
    if (dwrite_factory_) {
        dwrite_factory_->Release();
        dwrite_factory_ = nullptr;
    }
    if (d2d_factory_) {
        d2d_factory_->Release();
        d2d_factory_ = nullptr;
    }
    if (hwnd_) {
        DestroyWindow(hwnd_);
        hwnd_ = nullptr;
    }
    visible_ = false;
}

bool CandidateWindow::EnsureD2D() {
    if (!d2d_factory_) {
        if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &d2d_factory_))) {
            return false;
        }
    }
    if (!dwrite_factory_) {
        if (FAILED(DWriteCreateFactory(
                DWRITE_FACTORY_TYPE_SHARED,
                __uuidof(IDWriteFactory),
                reinterpret_cast<IUnknown**>(&dwrite_factory_)))) {
            return false;
        }
    }
    if (!dc_target_ && d2d_factory_) {
        D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
            D2D1_RENDER_TARGET_TYPE_DEFAULT,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f,
            96.0f
        );
        if (FAILED(d2d_factory_->CreateDCRenderTarget(&props, &dc_target_))) {
            return false;
        }
    }
    return dc_target_ != nullptr && dwrite_factory_ != nullptr;
}

void CandidateWindow::DrawSoftShadow(
    ID2D1RenderTarget* rt,
    float width,
    float height,
    float corner_radius
) {
    if (!rt) return;
    struct ShadowLayer {
        float spread;
        float dy;
        float alpha;
    };
    const ShadowLayer layers[] = {
        {5.5f, 3.0f, 0.035f},
        {3.5f, 2.0f, 0.06f},
        {1.8f, 1.0f, 0.085f},
    };
    for (const auto& l : layers) {
        ID2D1SolidColorBrush* sb = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(0.0f, 0.0f, 0.0f, l.alpha), &sb)) && sb) {
            const D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(
                D2D1::RectF(-l.spread, -l.spread + l.dy, width + l.spread, height + l.spread + l.dy),
                corner_radius + l.spread * 0.6f,
                corner_radius + l.spread * 0.6f
            );
            rt->FillRoundedRectangle(rr, sb);
            sb->Release();
        }
    }
}

CandidateLayoutResult CandidateWindow::ComputeDWriteLayout(
    IDWriteFactory* dwrite,
    const KeyResultPayload& res,
    CandidateOrientationPref orientation,
    float font_size
) {
    return ComputeCandidateLayout(
        res,
        orientation,
        font_size,
        [dwrite](const std::string& utf8, float fsz, bool bold, bool mono) {
            return MeasureDWriteTextDip(dwrite, utf8, fsz, bold, mono);
        }
    );
}

ExpandedGridLayoutResult CandidateWindow::ComputeExpandedDWriteLayout(
    IDWriteFactory* dwrite,
    const KeyResultPayload& res,
    const ExpandedGridState& state,
    float font_size
) {
    return ComputeExpandedGridLayout(
        res,
        state,
        font_size,
        [dwrite](const std::string& utf8, float fsz, bool bold, bool mono) {
            return MeasureDWriteTextDip(dwrite, utf8, fsz, bold, mono);
        }
    );
}

void CandidateWindow::PaintIntoTarget(
    ID2D1RenderTarget* rt,
    IDWriteFactory* dwrite,
    const CandidateLayoutResult& layout,
    const CandidatePalette& palette,
    const std::string& preedit_text,
    uint32_t preedit_caret_utf16,
    float font_size,
    int32_t hover_index,
    bool hover_prev,
    bool hover_next,
    bool hover_expand,
    bool has_prev,
    bool has_next
) {
    if (!rt) return;
    const float clamped_font = std::clamp(font_size, 12.0f, 22.0f);
    const float preedit_font = std::max(11.0f, clamped_font - 2.0f);
    const float index_font = std::max(11.0f, clamped_font - 3.0f);
    const float comment_font = std::max(10.0f, clamped_font - 4.0f);

    const D2D1_ROUNDED_RECT panel_rr = D2D1::RoundedRect(
        D2D1::RectF(0.5f, 0.5f, layout.width - 0.5f, layout.height - 0.5f),
        layout.corner_radius,
        layout.corner_radius
    );

    ID2D1SolidColorBrush* bg_brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.background), &bg_brush)) && bg_brush) {
        rt->FillRoundedRectangle(panel_rr, bg_brush);
        bg_brush->Release();
    }

    ID2D1SolidColorBrush* border_brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.border), &border_brush)) && border_brush) {
        rt->DrawRoundedRectangle(panel_rr, border_brush, 1.0f);
        border_brush->Release();
    }

    if (!preedit_text.empty() && layout.preedit_rect.width > 0.0f) {
        DrawDWriteString(
            rt,
            dwrite,
            preedit_text,
            layout.preedit_rect,
            preedit_font,
            true,
            true,
            palette.secondary_text
        );
        const std::u16string u16 = Utf8ToUtf16(preedit_text);
        if (preedit_caret_utf16 < u16.size()) {
            ID2D1SolidColorBrush* caret_brush = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.index_text), &caret_brush)) && caret_brush) {
                rt->DrawLine(
                    D2D1::Point2F(layout.preedit_caret_x, layout.preedit_rect.y + 1.0f),
                    D2D1::Point2F(layout.preedit_caret_x, layout.preedit_rect.y + layout.preedit_rect.height - 1.0f),
                    caret_brush,
                    1.5f
                );
                caret_brush->Release();
            }
        }
    }

    auto draw_badge = [&](RectF r, const std::string& label) {
        ID2D1SolidColorBrush* bbg = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.badge_background), &bbg)) && bbg) {
            rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(r.x, r.y, r.x + r.width, r.y + r.height), 4.0f, 4.0f), bbg);
            bbg->Release();
        }
        DrawDWriteString(rt, dwrite, label, r, 10.0f, true, false, palette.secondary_text, DWRITE_TEXT_ALIGNMENT_CENTER);
    };

    if (layout.show_enter_english_badge) {
        draw_badge(layout.enter_badge_rect, "Enter \xE8\x8B\xB1\xE6\x96\x87");
    }
    if (!layout.charset_badge_text.empty() && layout.charset_badge_rect.width > 0.0f) {
        draw_badge(layout.charset_badge_rect, layout.charset_badge_text);
    }

    for (const auto& item : layout.items) {
        const bool is_hover = (static_cast<int32_t>(item.index_in_page) == hover_index) && !item.highlighted;
        if (item.highlighted || is_hover) {
            ColorRgba fill = item.highlighted
                ? palette.highlight_fill
                : ColorRgba{palette.highlight_fill.r, palette.highlight_fill.g, palette.highlight_fill.b, 36};
            ID2D1SolidColorBrush* hb = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(fill), &hb)) && hb) {
                rt->FillRoundedRectangle(
                    D2D1::RoundedRect(
                        D2D1::RectF(item.pill_rect.x, item.pill_rect.y, item.pill_rect.x + item.pill_rect.width, item.pill_rect.y + item.pill_rect.height),
                        6.0f,
                        6.0f
                    ),
                    hb
                );
                hb->Release();
            }
        }

        const ColorRgba idx_color = item.highlighted
            ? ColorRgba{palette.highlight_text.r, palette.highlight_text.g, palette.highlight_text.b, 230}
            : palette.index_text;
        const ColorRgba txt_color = item.highlighted ? palette.highlight_text : palette.primary_text;
        const ColorRgba cmt_color = item.highlighted
            ? ColorRgba{palette.highlight_text.r, palette.highlight_text.g, palette.highlight_text.b, 205}
            : palette.secondary_text;

        DrawDWriteString(rt, dwrite, item.index_label, item.index_rect, index_font, true, false, idx_color);
        DrawDWriteString(rt, dwrite, item.text, item.text_rect, clamped_font, item.highlighted, false, txt_color);
        if (!item.comment.empty()) {
            DrawDWriteString(rt, dwrite, item.comment, item.comment_rect, comment_font, false, false, cmt_color);
        }
    }

    if (layout.show_pager) {
        auto draw_pager = [&](RectF r, ChevronDir dir, bool enabled, bool hovered) {
            if (hovered && enabled) {
                ID2D1SolidColorBrush* hb = nullptr;
                if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.badge_background), &hb)) && hb) {
                    rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(r.x, r.y, r.x + r.width, r.y + r.height), 4.0f, 4.0f), hb);
                    hb->Release();
                }
            }
            ColorRgba c = enabled
                ? palette.primary_text
                : ColorRgba{palette.secondary_text.r, palette.secondary_text.g, palette.secondary_text.b, 100};
            DrawVectorChevron(rt, r, dir, c);
        };
        draw_pager(layout.prev_page_rect, ChevronDir::Left, has_prev, hover_prev);
        draw_pager(layout.next_page_rect, ChevronDir::Right, has_next, hover_next);
        draw_pager(layout.expand_btn_rect, ChevronDir::Down, true, hover_expand);
    }
}

void CandidateWindow::PaintExpandedIntoTarget(
    ID2D1RenderTarget* rt,
    IDWriteFactory* dwrite,
    const ExpandedGridLayoutResult& layout,
    const CandidatePalette& palette,
    const std::string& preedit_text,
    uint32_t preedit_caret_utf16,
    float font_size,
    CandidateGridFilter active_filter,
    int32_t hover_display_index,
    bool hover_filter_all,
    bool hover_filter_single,
    bool hover_collapse
) {
    if (!rt) return;
    const float clamped_font = std::clamp(font_size, 12.0f, 22.0f);
    const float preedit_font = std::max(11.0f, clamped_font - 2.0f);
    const float index_font = std::max(10.0f, clamped_font - 4.0f);

    const D2D1_ROUNDED_RECT panel_rr = D2D1::RoundedRect(
        D2D1::RectF(0.5f, 0.5f, layout.width - 0.5f, layout.height - 0.5f),
        layout.corner_radius,
        layout.corner_radius
    );

    ID2D1SolidColorBrush* bg_brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.background), &bg_brush)) && bg_brush) {
        rt->FillRoundedRectangle(panel_rr, bg_brush);
        bg_brush->Release();
    }
    ID2D1SolidColorBrush* border_brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.border), &border_brush)) && border_brush) {
        rt->DrawRoundedRectangle(panel_rr, border_brush, 1.0f);
        border_brush->Release();
    }

    if (!preedit_text.empty() && layout.preedit_rect.width > 0.0f) {
        DrawDWriteString(rt, dwrite, preedit_text, layout.preedit_rect, preedit_font, true, true, palette.secondary_text);
        const std::u16string u16 = Utf8ToUtf16(preedit_text);
        if (preedit_caret_utf16 < u16.size()) {
            ID2D1SolidColorBrush* caret_brush = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.index_text), &caret_brush)) && caret_brush) {
                rt->DrawLine(
                    D2D1::Point2F(layout.preedit_caret_x, layout.preedit_rect.y + 1.0f),
                    D2D1::Point2F(layout.preedit_caret_x, layout.preedit_rect.y + layout.preedit_rect.height - 1.0f),
                    caret_brush,
                    1.5f
                );
                caret_brush->Release();
            }
        }
    }

    auto draw_pill = [&](RectF r, const std::string& label, bool selected, bool hovered) {
        ColorRgba bg = selected ? palette.highlight_fill : palette.badge_background;
        if (!selected && hovered) {
            bg.a = static_cast<uint8_t>(std::min(255, static_cast<int>(bg.a) + 28));
        }
        ID2D1SolidColorBrush* pb = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(bg), &pb)) && pb) {
            rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(r.x, r.y, r.x + r.width, r.y + r.height), 5.0f, 5.0f), pb);
            pb->Release();
        }
        const ColorRgba fg = selected ? palette.highlight_text : palette.secondary_text;
        DrawDWriteString(rt, dwrite, label, r, 10.0f, selected, false, fg, DWRITE_TEXT_ALIGNMENT_CENTER);
    };

    if (layout.show_filter_tabs) {
        draw_pill(layout.filter_all_rect, layout.filter_all_label, active_filter == CandidateGridFilter::All, hover_filter_all);
        draw_pill(layout.filter_single_rect, layout.filter_single_label, active_filter == CandidateGridFilter::SingleChar, hover_filter_single);
    } else if (!layout.count_badge_label.empty()) {
        draw_pill(layout.count_badge_rect, layout.count_badge_label, false, false);
    }
    if (!layout.charset_badge_text.empty()) {
        draw_pill(layout.charset_badge_rect, layout.charset_badge_text, false, false);
    }
    if (hover_collapse) {
        ID2D1SolidColorBrush* hb = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(palette.badge_background), &hb)) && hb) {
            const RectF& cr = layout.collapse_btn_rect;
            rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(cr.x, cr.y, cr.x + cr.width, cr.y + cr.height), 4.0f, 4.0f), hb);
            hb->Release();
        }
    }
    DrawVectorChevron(rt, layout.collapse_btn_rect, ChevronDir::Up, palette.primary_text);

    // Clipped scrollable grid viewport
    const D2D1_RECT_F clip_rc = D2D1::RectF(
        layout.viewport_rect.x,
        layout.viewport_rect.y,
        layout.viewport_rect.x + layout.viewport_rect.width,
        layout.viewport_rect.y + layout.viewport_rect.height
    );
    rt->PushAxisAlignedClip(clip_rc, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);

    for (const auto& cell : layout.cells) {
        if (cell.rect.y + cell.rect.height < layout.viewport_rect.y - 2.0f ||
            cell.rect.y > layout.viewport_rect.y + layout.viewport_rect.height + 2.0f) {
            continue;
        }
        const bool is_hover = (static_cast<int32_t>(cell.display_index) == hover_display_index) && !cell.highlighted;
        if (cell.highlighted || is_hover || cell.active_row) {
            ColorRgba fill = cell.highlighted
                ? palette.highlight_fill
                : (is_hover
                    ? ColorRgba{palette.highlight_fill.r, palette.highlight_fill.g, palette.highlight_fill.b, 36}
                    : palette.badge_background);
            ID2D1SolidColorBrush* cb = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(fill), &cb)) && cb) {
                rt->FillRoundedRectangle(
                    D2D1::RoundedRect(
                        D2D1::RectF(cell.rect.x, cell.rect.y, cell.rect.x + cell.rect.width, cell.rect.y + cell.rect.height),
                        6.0f,
                        6.0f
                    ),
                    cb
                );
                cb->Release();
            }
        }

        const ColorRgba idx_color = cell.highlighted
            ? ColorRgba{palette.highlight_text.r, palette.highlight_text.g, palette.highlight_text.b, 230}
            : palette.index_text;
        const ColorRgba txt_color = cell.highlighted ? palette.highlight_text : palette.primary_text;

        if (cell.active_row && !cell.index_label.empty()) {
            DrawDWriteString(rt, dwrite, cell.index_label, cell.index_rect, index_font, true, false, idx_color, DWRITE_TEXT_ALIGNMENT_CENTER);
            DrawDWriteString(rt, dwrite, cell.text, cell.text_rect, clamped_font, cell.highlighted, false, txt_color, DWRITE_TEXT_ALIGNMENT_LEADING, true);
        } else {
            DrawDWriteString(rt, dwrite, cell.text, cell.text_rect, clamped_font, cell.highlighted, false, txt_color, DWRITE_TEXT_ALIGNMENT_CENTER, true);
        }
    }

    if (layout.show_scrollbar) {
        ColorRgba track_col{palette.secondary_text.r, palette.secondary_text.g, palette.secondary_text.b, 35};
        ColorRgba thumb_col{palette.secondary_text.r, palette.secondary_text.g, palette.secondary_text.b, 130};
        ID2D1SolidColorBrush* tb = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(track_col), &tb)) && tb) {
            const RectF& tr = layout.scrollbar_track_rect;
            rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(tr.x, tr.y, tr.x + tr.width, tr.y + tr.height), 2.5f, 2.5f), tb);
            tb->Release();
        }
        ID2D1SolidColorBrush* thb = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(thumb_col), &thb)) && thb) {
            const RectF& th = layout.scrollbar_thumb_rect;
            rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(th.x, th.y, th.x + th.width, th.y + th.height), 2.5f, 2.5f), thb);
            thb->Release();
        }
    }
    rt->PopAxisAlignedClip();

    // Footer hint + counter
    DrawDWriteString(rt, dwrite, layout.footer_hint_text, layout.footer_hint_rect, 10.0f, false, false, palette.secondary_text);
    DrawDWriteString(rt, dwrite, layout.footer_count_text, layout.footer_count_rect, 10.0f, true, true, palette.secondary_text, DWRITE_TEXT_ALIGNMENT_TRAILING);
}

void CandidateWindow::ShowOrUpdate(const KeyResultPayload& res, const CaretRectDto& caret_rect, const WinAppConfig& cfg) {
    ExpandedGridState empty_grid{};
    ShowOrUpdate(res, empty_grid, caret_rect, cfg);
}

namespace {

bool CaretAnchorMatches(const CaretRectDto& a, const CaretRectDto& b) {
    if (!b.valid) return true;
    return a.valid && a.left == b.left && a.top == b.top && a.bottom == b.bottom;
}

bool CandidatesEqual(const std::vector<CandidateDto>& a, const std::vector<CandidateDto>& b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); ++i) {
        if (a[i].text != b[i].text || a[i].comment != b[i].comment) return false;
    }
    return true;
}

bool KeyResultVisuallyEqual(const KeyResultPayload& a, const KeyResultPayload& b) {
    return a.preedit_text == b.preedit_text &&
           a.preedit_caret_utf16 == b.preedit_caret_utf16 &&
           a.highlighted_index == b.highlighted_index &&
           a.page_index == b.page_index &&
           a.total_pages == b.total_pages &&
           a.has_prev_page == b.has_prev_page &&
           a.has_next_page == b.has_next_page &&
           a.charset_mode == b.charset_mode &&
           CandidatesEqual(a.candidates, b.candidates);
}

bool ExpandedGridVisuallyEqual(const ExpandedGridState& a, const ExpandedGridState& b) {
    if (a.active != b.active) return false;
    if (!a.active) return true;
    if (a.filter != b.filter ||
        a.columns != b.columns ||
        a.highlighted_display_index != b.highlighted_display_index ||
        a.scroll_row_offset != b.scroll_row_offset ||
        a.all_candidates.size() != b.all_candidates.size()) {
        return false;
    }
    for (size_t i = 0; i < a.all_candidates.size(); ++i) {
        if (a.all_candidates[i].global_index != b.all_candidates[i].global_index ||
            a.all_candidates[i].text != b.all_candidates[i].text ||
            a.all_candidates[i].comment != b.all_candidates[i].comment) {
            return false;
        }
    }
    return true;
}

} // namespace

void CandidateWindow::ShowOrUpdate(
    const KeyResultPayload& res,
    const ExpandedGridState& expanded_grid,
    const CaretRectDto& caret_rect,
    const WinAppConfig& cfg
) {
    if (!hwnd_) return;
    if (res.preedit_text.empty() && res.candidates.empty()) {
        Hide();
        return;
    }

    if (visible_ &&
        CaretAnchorMatches(last_caret_, caret_rect) &&
        KeyResultVisuallyEqual(last_result_, res) &&
        ExpandedGridVisuallyEqual(last_expanded_, expanded_grid) &&
        last_config_.candidate_orientation == cfg.candidate_orientation &&
        last_config_.candidate_theme == cfg.candidate_theme &&
        last_config_.candidate_font_size == cfg.candidate_font_size) {
        if (caret_rect.valid) {
            last_caret_ = caret_rect;
        }
        return;
    }

    last_result_ = res;
    last_expanded_ = expanded_grid;
    last_config_ = cfg;
    if (caret_rect.valid) {
        last_caret_ = caret_rect;
    }
    hover_index_ = -1;
    hover_prev_ = false;
    hover_next_ = false;
    hover_expand_ = false;
    hover_grid_index_ = -1;
    hover_filter_all_ = false;
    hover_filter_single_ = false;
    hover_collapse_ = false;
    RenderAndPresent(cfg, last_caret_);
}

void CandidateWindow::RefreshAppearanceIfVisible(const WinAppConfig& cfg) {
    if (!visible_ || !hwnd_) return;
    last_config_ = cfg;
    RenderAndPresent(cfg, last_caret_);
}

void CandidateWindow::RenderAndPresent(const WinAppConfig& cfg, const CaretRectDto& caret_rect) {
    if (!hwnd_ || !EnsureD2D()) return;

    POINT anchor_pt{caret_rect.valid ? caret_rect.left : 100, caret_rect.valid ? caret_rect.bottom : 100};
    HMONITOR mon = MonitorFromPoint(anchor_pt, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(mon, &mi);

    const UINT dpi = [this, mon]() -> UINT {
        using GetDpiForMonitorFn = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
        static HMODULE shcore = LoadLibraryW(L"shcore.dll");
        if (shcore) {
            if (auto fn = reinterpret_cast<GetDpiForMonitorFn>(GetProcAddress(shcore, "GetDpiForMonitor"))) {
                UINT dx = 96, dy = 96;
                if (SUCCEEDED(fn(mon, 0 /*MDT_EFFECTIVE_DPI*/, &dx, &dy)) && dx > 0) {
                    return dx;
                }
            }
        }
        return GetDpiForWindow(hwnd_);
    }();
    dpi_scale_ = dpi > 0 ? (static_cast<float>(dpi) / 96.0f) : 1.0f;

    float panel_dip_w = 0.0f;
    float panel_dip_h = 0.0f;
    float corner_radius = 10.0f;

    if (last_expanded_.active) {
        expanded_layout_ = ComputeExpandedDWriteLayout(
            dwrite_factory_,
            last_result_,
            last_expanded_,
            static_cast<float>(cfg.candidate_font_size)
        );
        panel_dip_w = expanded_layout_.width;
        panel_dip_h = expanded_layout_.height;
        corner_radius = expanded_layout_.corner_radius;
    } else {
        layout_ = ComputeDWriteLayout(
            dwrite_factory_,
            last_result_,
            cfg.candidate_orientation,
            static_cast<float>(cfg.candidate_font_size)
        );
        panel_dip_w = layout_.width;
        panel_dip_h = layout_.height;
        corner_radius = layout_.corner_radius;
    }

    const int32_t panel_px_w = std::max(1, static_cast<int32_t>(std::ceil(panel_dip_w * dpi_scale_)));
    const int32_t panel_px_h = std::max(1, static_cast<int32_t>(std::ceil(panel_dip_h * dpi_scale_)));

    const int32_t pad_left_px = static_cast<int32_t>(std::lround(kShadowPadLeft * dpi_scale_));
    const int32_t pad_top_px = static_cast<int32_t>(std::lround(kShadowPadTop * dpi_scale_));
    const int32_t pad_right_px = static_cast<int32_t>(std::lround(kShadowPadRight * dpi_scale_));
    const int32_t pad_bottom_px = static_cast<int32_t>(std::lround(kShadowPadBottom * dpi_scale_));

    const int32_t total_px_w = panel_px_w + pad_left_px + pad_right_px;
    const int32_t total_px_h = panel_px_h + pad_top_px + pad_bottom_px;

    const PixelRect work{mi.rcWork.left, mi.rcWork.top, mi.rcWork.right, mi.rcWork.bottom};
    const PixelRect panel_target = ClampPopupToWorkArea(panel_px_w, panel_px_h, caret_rect, work, dpi_scale_);
    const int32_t wnd_x = panel_target.left - pad_left_px;
    const int32_t wnd_y = panel_target.top - pad_top_px;

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = total_px_w;
    bmi.bmiHeader.biHeight = -total_px_h;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen_dc = GetDC(nullptr);
    HDC mem_dc = CreateCompatibleDC(screen_dc);
    HBITMAP dib = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (dib && mem_dc) {
        HGDIOBJ old_bmp = SelectObject(mem_dc, dib);
        RECT bind_rc{0, 0, total_px_w, total_px_h};
        dc_target_->BindDC(mem_dc, &bind_rc);
        dc_target_->SetDpi(96.0f * dpi_scale_, 96.0f * dpi_scale_);
        dc_target_->BeginDraw();
        dc_target_->Clear(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f));
        dc_target_->SetTransform(D2D1::Matrix3x2F::Translation(kShadowPadLeft, kShadowPadTop));

        DrawSoftShadow(dc_target_, panel_dip_w, panel_dip_h, corner_radius);

        const CandidatePalette palette = GetCandidatePalette(cfg.candidate_theme, IsWindowsSystemDarkMode());
        if (last_expanded_.active) {
            PaintExpandedIntoTarget(
                dc_target_,
                dwrite_factory_,
                expanded_layout_,
                palette,
                last_result_.preedit_text,
                last_result_.preedit_caret_utf16,
                static_cast<float>(cfg.candidate_font_size),
                last_expanded_.filter,
                hover_grid_index_,
                hover_filter_all_,
                hover_filter_single_,
                hover_collapse_
            );
        } else {
            PaintIntoTarget(
                dc_target_,
                dwrite_factory_,
                layout_,
                palette,
                last_result_.preedit_text,
                last_result_.preedit_caret_utf16,
                static_cast<float>(cfg.candidate_font_size),
                hover_index_,
                hover_prev_,
                hover_next_,
                hover_expand_,
                last_result_.has_prev_page,
                last_result_.has_next_page
            );
        }

        dc_target_->SetTransform(D2D1::Matrix3x2F::Identity());
        dc_target_->EndDraw();

        POINT dst_pt{wnd_x, wnd_y};
        SIZE wnd_sz{total_px_w, total_px_h};
        POINT src_pt{0, 0};
        BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        UpdateLayeredWindow(hwnd_, screen_dc, &dst_pt, &wnd_sz, mem_dc, &src_pt, 0, &bf, ULW_ALPHA);

        SelectObject(mem_dc, old_bmp);
    }
    if (dib) DeleteObject(dib);
    if (mem_dc) DeleteDC(mem_dc);
    if (screen_dc) ReleaseDC(nullptr, screen_dc);

    if (!visible_) {
        SetWindowPos(
            hwnd_,
            HWND_TOPMOST,
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW
        );
        visible_ = true;
    }
}

void CandidateWindow::Hide() {
    if (!hwnd_) return;
    ShowWindow(hwnd_, SW_HIDE);
    visible_ = false;
    last_caret_ = CaretRectDto{};
    hover_index_ = -1;
    hover_prev_ = false;
    hover_next_ = false;
    hover_expand_ = false;
    hover_grid_index_ = -1;
    hover_filter_all_ = false;
    hover_filter_single_ = false;
    hover_collapse_ = false;
}

LRESULT CALLBACK CandidateWindow::WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<CandidateWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) return self->HandleMessage(msg, wParam, lParam);
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CandidateWindow::HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;

        case WM_SETCURSOR: {
            if (LOWORD(lParam) == HTCLIENT) {
                const bool interactive = last_expanded_.active
                    ? (hover_grid_index_ >= 0 || hover_filter_all_ || hover_filter_single_ || hover_collapse_)
                    : (hover_index_ >= 0 || (hover_prev_ && last_result_.has_prev_page) || (hover_next_ && last_result_.has_next_page) || hover_expand_);
                SetCursor(LoadCursorW(nullptr, interactive ? IDC_HAND : IDC_ARROW));
                return TRUE;
            }
            break;
        }

        case WM_MOUSEMOVE: {
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kShadowPadLeft;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kShadowPadTop;

            if (last_expanded_.active) {
                const ExpandedGridHitTest hit = HitTestExpandedGridLayout(expanded_layout_, dip_x, dip_y);
                const int32_t next_cell = (hit.type == ExpandedGridHitType::Cell) ? static_cast<int32_t>(hit.display_index) : -1;
                const bool next_all = (hit.type == ExpandedGridHitType::FilterAll);
                const bool next_single = (hit.type == ExpandedGridHitType::FilterSingle);
                const bool next_collapse = (hit.type == ExpandedGridHitType::Collapse);
                if (next_cell != hover_grid_index_ || next_all != hover_filter_all_ ||
                    next_single != hover_filter_single_ || next_collapse != hover_collapse_) {
                    hover_grid_index_ = next_cell;
                    hover_filter_all_ = next_all;
                    hover_filter_single_ = next_single;
                    hover_collapse_ = next_collapse;
                    RenderAndPresent(last_config_, last_caret_);
                }
            } else {
                const LayoutHitTest hit = HitTestCandidateLayout(layout_, dip_x, dip_y);
                const int32_t next_hover = (hit.type == LayoutHitType::Candidate) ? static_cast<int32_t>(hit.candidate_index) : -1;
                const bool next_prev = (hit.type == LayoutHitType::PrevPage);
                const bool next_next = (hit.type == LayoutHitType::NextPage);
                const bool next_expand = (hit.type == LayoutHitType::ExpandToggle);
                if (next_hover != hover_index_ || next_prev != hover_prev_ ||
                    next_next != hover_next_ || next_expand != hover_expand_) {
                    hover_index_ = next_hover;
                    hover_prev_ = next_prev;
                    hover_next_ = next_next;
                    hover_expand_ = next_expand;
                    RenderAndPresent(last_config_, last_caret_);
                }
            }
            TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd_, 0};
            TrackMouseEvent(&tme);
            return 0;
        }

        case WM_MOUSELEAVE:
            if (hover_index_ != -1 || hover_prev_ || hover_next_ || hover_expand_ ||
                hover_grid_index_ != -1 || hover_filter_all_ || hover_filter_single_ || hover_collapse_) {
                hover_index_ = -1;
                hover_prev_ = false;
                hover_next_ = false;
                hover_expand_ = false;
                hover_grid_index_ = -1;
                hover_filter_all_ = false;
                hover_filter_single_ = false;
                hover_collapse_ = false;
                RenderAndPresent(last_config_, last_caret_);
            }
            return 0;

        case WM_LBUTTONDOWN: {
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kShadowPadLeft;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kShadowPadTop;

            if (last_expanded_.active) {
                const ExpandedGridHitTest hit = HitTestExpandedGridLayout(expanded_layout_, dip_x, dip_y);
                if (hit.type == ExpandedGridHitType::Cell && callbacks_.on_select_global) {
                    callbacks_.on_select_global(hit.global_index);
                } else if (hit.type == ExpandedGridHitType::FilterAll && callbacks_.on_change_filter) {
                    callbacks_.on_change_filter(CandidateGridFilter::All);
                } else if (hit.type == ExpandedGridHitType::FilterSingle && callbacks_.on_change_filter) {
                    callbacks_.on_change_filter(CandidateGridFilter::SingleChar);
                } else if (hit.type == ExpandedGridHitType::Collapse && callbacks_.on_toggle_expand) {
                    callbacks_.on_toggle_expand();
                } else if (hit.type == ExpandedGridHitType::ScrollbarTrack && callbacks_.on_scroll_to_row) {
                    callbacks_.on_scroll_to_row(hit.target_scroll_row);
                }
            } else {
                const LayoutHitTest hit = HitTestCandidateLayout(layout_, dip_x, dip_y);
                if (hit.type == LayoutHitType::Candidate && callbacks_.on_select) {
                    callbacks_.on_select(hit.candidate_index);
                } else if (hit.type == LayoutHitType::PrevPage && callbacks_.on_step && last_result_.has_prev_page) {
                    callbacks_.on_step(false);
                } else if (hit.type == LayoutHitType::NextPage && callbacks_.on_step && last_result_.has_next_page) {
                    callbacks_.on_step(true);
                } else if (hit.type == LayoutHitType::ExpandToggle && callbacks_.on_toggle_expand) {
                    callbacks_.on_toggle_expand();
                }
            }
            return 0;
        }

        case WM_MOUSEWHEEL: {
            const short delta = GET_WHEEL_DELTA_WPARAM(wParam);
            if (delta != 0) {
                if (last_expanded_.active && callbacks_.on_scroll_grid) {
                    const int32_t rows = (delta > 0) ? -1 : 1;
                    callbacks_.on_scroll_grid(rows);
                } else if (!last_expanded_.active && last_result_.total_pages > 1 && callbacks_.on_step) {
                    if (delta < 0 && last_result_.has_next_page) {
                        callbacks_.on_step(true);
                    } else if (delta > 0 && last_result_.has_prev_page) {
                        callbacks_.on_step(false);
                    }
                }
            }
            return 0;
        }

        default:
            return DefWindowProcW(hwnd_, msg, wParam, lParam);
    }
    return DefWindowProcW(hwnd_, msg, wParam, lParam);
}

} // namespace zhuo::win
