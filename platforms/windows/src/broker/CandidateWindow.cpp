#include "CandidateWindow.h"

#include <dwmapi.h>

#include <algorithm>
#include <cmath>

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

namespace zhuo::win {

namespace {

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
    DWRITE_TEXT_ALIGNMENT align = DWRITE_TEXT_ALIGNMENT_LEADING
) {
    if (!rt || !dwrite || utf8.empty()) return;
    const std::wstring w = Utf8ToWide(utf8);
    if (w.empty()) return;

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
        return;
    }
    fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    fmt->SetTextAlignment(align);
    fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);

    ID2D1SolidColorBrush* brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2DColor(color), &brush)) && brush) {
        const D2D1_RECT_F d2d_rect = D2D1::RectF(rect.x, rect.y, rect.x + rect.width + 2.0f, rect.y + rect.height);
        rt->DrawTextW(w.c_str(), static_cast<UINT32>(w.size()), fmt, d2d_rect, brush);
        brush->Release();
    }
    fmt->Release();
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
    on_select_ = std::move(on_select);
    on_step_ = std::move(on_step);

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

    const DWORD corner = DWMWCP_ROUND;
    DwmSetWindowAttribute(hwnd_, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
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
    bool has_prev,
    bool has_next
) {
    if (!rt) return;
    const float clamped_font = std::clamp(font_size, 12.0f, 22.0f);
    const float preedit_font = std::max(11.0f, clamped_font - 2.0f);
    const float index_font = std::max(11.0f, clamped_font - 3.0f);
    const float comment_font = std::max(10.0f, clamped_font - 4.0f);

    rt->Clear(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f));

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
        auto draw_pager = [&](RectF r, const char* sym, bool enabled, bool hovered) {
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
            DrawDWriteString(rt, dwrite, sym, r, 11.0f, true, false, c, DWRITE_TEXT_ALIGNMENT_CENTER);
        };
        draw_pager(layout.prev_page_rect, "<", has_prev, hover_prev);
        draw_pager(layout.next_page_rect, ">", has_next, hover_next);
    }
}

void CandidateWindow::ShowOrUpdate(const KeyResultPayload& res, const CaretRectDto& caret_rect, const WinAppConfig& cfg) {
    if (!hwnd_) return;
    if (res.preedit_text.empty() && res.candidates.empty()) {
        Hide();
        return;
    }

    last_result_ = res;
    last_config_ = cfg;
    if (caret_rect.valid) {
        last_caret_ = caret_rect;
    }
    hover_index_ = -1;
    hover_prev_ = false;
    hover_next_ = false;
    RenderAndPresent(cfg, last_caret_);
}

void CandidateWindow::RenderAndPresent(const WinAppConfig& cfg, const CaretRectDto& caret_rect) {
    if (!hwnd_ || !EnsureD2D()) return;

    POINT anchor_pt{caret_rect.valid ? caret_rect.left : 100, caret_rect.valid ? caret_rect.bottom : 100};
    HMONITOR mon = MonitorFromPoint(anchor_pt, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(mon, &mi);

    const UINT dpi = GetDpiForWindow(hwnd_);
    dpi_scale_ = dpi > 0 ? (static_cast<float>(dpi) / 96.0f) : 1.0f;

    layout_ = ComputeDWriteLayout(
        dwrite_factory_,
        last_result_,
        cfg.candidate_orientation,
        static_cast<float>(cfg.candidate_font_size)
    );

    const int32_t px_w = std::max(1, static_cast<int32_t>(std::ceil(layout_.width * dpi_scale_)));
    const int32_t px_h = std::max(1, static_cast<int32_t>(std::ceil(layout_.height * dpi_scale_)));

    const PixelRect work{mi.rcWork.left, mi.rcWork.top, mi.rcWork.right, mi.rcWork.bottom};
    const PixelRect target = ClampPopupToWorkArea(px_w, px_h, caret_rect, work, dpi_scale_);

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = px_w;
    bmi.bmiHeader.biHeight = -px_h;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen_dc = GetDC(nullptr);
    HDC mem_dc = CreateCompatibleDC(screen_dc);
    HBITMAP dib = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (dib && mem_dc) {
        HGDIOBJ old_bmp = SelectObject(mem_dc, dib);
        RECT bind_rc{0, 0, px_w, px_h};
        dc_target_->BindDC(mem_dc, &bind_rc);
        dc_target_->SetDpi(96.0f * dpi_scale_, 96.0f * dpi_scale_);
        dc_target_->BeginDraw();

        const CandidatePalette palette = GetCandidatePalette(cfg.candidate_theme, IsWindowsSystemDarkMode());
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
            last_result_.has_prev_page,
            last_result_.has_next_page
        );

        dc_target_->EndDraw();

        POINT dst_pt{target.left, target.top};
        SIZE wnd_sz{px_w, px_h};
        POINT src_pt{0, 0};
        BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        UpdateLayeredWindow(hwnd_, screen_dc, &dst_pt, &wnd_sz, mem_dc, &src_pt, 0, &bf, ULW_ALPHA);

        SelectObject(mem_dc, old_bmp);
    }
    if (dib) DeleteObject(dib);
    if (mem_dc) DeleteDC(mem_dc);
    if (screen_dc) ReleaseDC(nullptr, screen_dc);

    SetWindowPos(
        hwnd_,
        HWND_TOPMOST,
        target.left,
        target.top,
        px_w,
        px_h,
        SWP_NOACTIVATE | SWP_SHOWWINDOW
    );
    visible_ = true;
}

void CandidateWindow::Hide() {
    if (!hwnd_) return;
    ShowWindow(hwnd_, SW_HIDE);
    visible_ = false;
    hover_index_ = -1;
    hover_prev_ = false;
    hover_next_ = false;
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

        case WM_MOUSEMOVE: {
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_;
            const LayoutHitTest hit = HitTestCandidateLayout(layout_, dip_x, dip_y);
            int32_t next_hover = (hit.type == LayoutHitType::Candidate) ? static_cast<int32_t>(hit.candidate_index) : -1;
            bool next_prev = (hit.type == LayoutHitType::PrevPage);
            bool next_next = (hit.type == LayoutHitType::NextPage);
            if (next_hover != hover_index_ || next_prev != hover_prev_ || next_next != hover_next_) {
                hover_index_ = next_hover;
                hover_prev_ = next_prev;
                hover_next_ = next_next;
                RenderAndPresent(last_config_, last_caret_);
            }
            TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd_, 0};
            TrackMouseEvent(&tme);
            return 0;
        }

        case WM_MOUSELEAVE:
            if (hover_index_ != -1 || hover_prev_ || hover_next_) {
                hover_index_ = -1;
                hover_prev_ = false;
                hover_next_ = false;
                RenderAndPresent(last_config_, last_caret_);
            }
            return 0;

        case WM_LBUTTONDOWN: {
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_;
            const LayoutHitTest hit = HitTestCandidateLayout(layout_, dip_x, dip_y);
            if (hit.type == LayoutHitType::Candidate && on_select_) {
                on_select_(hit.candidate_index);
            } else if (hit.type == LayoutHitType::PrevPage && on_step_ && last_result_.has_prev_page) {
                on_step_(false);
            } else if (hit.type == LayoutHitType::NextPage && on_step_ && last_result_.has_next_page) {
                on_step_(true);
            }
            return 0;
        }

        default:
            return DefWindowProcW(hwnd_, msg, wParam, lParam);
    }
}

} // namespace zhuo::win
