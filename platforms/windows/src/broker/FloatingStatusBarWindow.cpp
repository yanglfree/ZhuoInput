#include "FloatingStatusBarWindow.h"

#include "CandidateWindow.h"

#include <commctrl.h>
#include <dwmapi.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>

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

constexpr float kBarShadowPadLeft = 7.0f;
constexpr float kBarShadowPadTop = 5.0f;
constexpr float kBarShadowPadRight = 7.0f;
constexpr float kBarShadowPadBottom = 9.0f;

D2D1_COLOR_F ToD2D(ColorRgba c) {
    return D2D1::ColorF(c.r / 255.0f, c.g / 255.0f, c.b / 255.0f, c.a / 255.0f);
}

float MeasureStatusTextDip(IDWriteFactory* dwrite, const std::string& utf8, float font_size, bool bold, bool monospace) {
    if (!dwrite || utf8.empty()) {
        return EstimateTextWidthDip(utf8, font_size, bold, monospace);
    }
    const std::wstring w = Utf8ToWide(utf8);
    if (w.empty()) return 0.0f;

    IDWriteTextFormat* fmt = nullptr;
    if (FAILED(dwrite->CreateTextFormat(
            monospace ? L"Consolas" : L"Microsoft YaHei UI",
            nullptr,
            bold ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_REGULAR,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            font_size,
            L"zh-CN",
            &fmt)) || !fmt) {
        return EstimateTextWidthDip(utf8, font_size, bold, monospace);
    }

    float width = EstimateTextWidthDip(utf8, font_size, bold, monospace);
    IDWriteTextLayout* layout = nullptr;
    if (SUCCEEDED(dwrite->CreateTextLayout(w.c_str(), static_cast<UINT32>(w.size()), fmt, 600.0f, 40.0f, &layout)) && layout) {
        DWRITE_TEXT_METRICS m{};
        if (SUCCEEDED(layout->GetMetrics(&m))) {
            width = std::ceil(m.widthIncludingTrailingWhitespace);
        }
        layout->Release();
    }
    fmt->Release();
    return width;
}

void DrawStatusString(
    ID2D1RenderTarget* rt,
    IDWriteFactory* dwrite,
    const std::string& utf8,
    RectF rect,
    float font_size,
    bool bold,
    ColorRgba color
) {
    if (!rt || !dwrite || utf8.empty()) return;
    const std::wstring w = Utf8ToWide(utf8);
    if (w.empty()) return;

    IDWriteTextFormat* fmt = nullptr;
    if (FAILED(dwrite->CreateTextFormat(
            L"Microsoft YaHei UI",
            nullptr,
            bold ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_REGULAR,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            font_size,
            L"zh-CN",
            &fmt)) || !fmt) {
        return;
    }
    fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
    fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);

    ID2D1SolidColorBrush* brush = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(color), &brush)) && brush) {
        rt->DrawTextW(w.c_str(), static_cast<UINT32>(w.size()), fmt, D2D1::RectF(rect.x, rect.y, rect.x + rect.width, rect.y + rect.height), brush);
        brush->Release();
    }
    fmt->Release();
}

void DrawGearIcon(ID2D1RenderTarget* rt, RectF r, ColorRgba color) {
    if (!rt) return;
    ID2D1SolidColorBrush* brush = nullptr;
    if (FAILED(rt->CreateSolidColorBrush(ToD2D(color), &brush)) || !brush) return;

    const float cx = r.x + r.width * 0.5f;
    const float cy = r.y + r.height * 0.5f;
    const float outer_r = 6.2f;
    const float inner_r = 4.3f;

    for (int i = 0; i < 8; ++i) {
        const float angle = static_cast<float>(i) * (3.14159265f / 4.0f);
        const float x0 = cx + inner_r * std::cos(angle);
        const float y0 = cy + inner_r * std::sin(angle);
        const float x1 = cx + outer_r * std::cos(angle);
        const float y1 = cy + outer_r * std::sin(angle);
        rt->DrawLine(D2D1::Point2F(x0, y0), D2D1::Point2F(x1, y1), brush, 1.8f);
    }
    rt->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), 4.0f, 4.0f), brush, 1.6f);
    rt->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), 1.4f, 1.4f), brush, 1.2f);
    brush->Release();
}

void DrawScreenshotViewfinderIcon(ID2D1RenderTarget* rt, RectF r, ColorRgba color) {
    if (!rt) return;
    ID2D1SolidColorBrush* brush = nullptr;
    if (FAILED(rt->CreateSolidColorBrush(ToD2D(color), &brush)) || !brush) return;
    const float cx = r.x + r.width * 0.5f;
    const float cy = r.y + r.height * 0.5f;
    const float half = 5.5f;
    const float leg = 3.2f;
    const float x0 = cx - half, x1 = cx + half;
    const float y0 = cy - half, y1 = cy + half;

    // 4 viewfinder corners
    rt->DrawLine(D2D1::Point2F(x0, y0 + leg), D2D1::Point2F(x0, y0), brush, 1.5f);
    rt->DrawLine(D2D1::Point2F(x0, y0), D2D1::Point2F(x0 + leg, y0), brush, 1.5f);

    rt->DrawLine(D2D1::Point2F(x1 - leg, y0), D2D1::Point2F(x1, y0), brush, 1.5f);
    rt->DrawLine(D2D1::Point2F(x1, y0), D2D1::Point2F(x1, y0 + leg), brush, 1.5f);

    rt->DrawLine(D2D1::Point2F(x0, y1 - leg), D2D1::Point2F(x0, y1), brush, 1.5f);
    rt->DrawLine(D2D1::Point2F(x0, y1), D2D1::Point2F(x0 + leg, y1), brush, 1.5f);

    rt->DrawLine(D2D1::Point2F(x1 - leg, y1), D2D1::Point2F(x1, y1), brush, 1.5f);
    rt->DrawLine(D2D1::Point2F(x1, y1), D2D1::Point2F(x1, y1 - leg), brush, 1.5f);

    // Inner lens / target dot
    rt->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), 2.1f, 2.1f), brush, 1.4f);
    brush->Release();
}

} // namespace

FloatingStatusBarWindow::~FloatingStatusBarWindow() {
    Destroy();
}

bool FloatingStatusBarWindow::Create(HINSTANCE hInstance, Callbacks callbacks) {
    callbacks_ = std::move(callbacks);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = &FloatingStatusBarWindow::WndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = L"ZhuoFloatingStatusBarWnd";
    RegisterClassExW(&wc);

    hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
        wc.lpszClassName,
        L"",
        WS_POPUP,
        0,
        0,
        220,
        34,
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

    tooltip_hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_NOACTIVATE,
        TOOLTIPS_CLASSW,
        nullptr,
        WS_POPUP | TTS_ALWAYSTIP | TTS_NOPREFIX,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        hwnd_,
        nullptr,
        hInstance,
        nullptr
    );
    if (tooltip_hwnd_) {
        TOOLINFOW ti{};
        ti.cbSize = sizeof(ti);
        ti.uFlags = TTF_SUBCLASS | TTF_IDISHWND;
        ti.hwnd = hwnd_;
        ti.uId = reinterpret_cast<UINT_PTR>(hwnd_);
        ti.lpszText = const_cast<wchar_t*>(L"");
        SendMessageW(tooltip_hwnd_, TTM_ADDTOOLW, 0, reinterpret_cast<LPARAM>(&ti));
        SendMessageW(tooltip_hwnd_, TTM_SETDELAYTIME, TTDT_INITIAL, 450);
    }

    EnsureD2D();
    return true;
}

void FloatingStatusBarWindow::Destroy() {
    if (tooltip_hwnd_) {
        DestroyWindow(tooltip_hwnd_);
        tooltip_hwnd_ = nullptr;
    }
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

bool FloatingStatusBarWindow::EnsureD2D() {
    if (!d2d_factory_) {
        if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &d2d_factory_))) return false;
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
        if (FAILED(d2d_factory_->CreateDCRenderTarget(&props, &dc_target_))) return false;
    }
    return dc_target_ != nullptr && dwrite_factory_ != nullptr;
}

void FloatingStatusBarWindow::ShowOrUpdate(const StatusBarVisualState& state, const WinAppConfig& cfg) {
    if (!hwnd_) return;
    if (!cfg.show_status_bar) {
        Hide();
        return;
    }
    state_ = state;
    config_ = cfg;
    RenderAndPresent(dragging_);
}

void FloatingStatusBarWindow::Hide() {
    if (!hwnd_) return;
    if (mouse_captured_) {
        ReleaseCapture();
        mouse_captured_ = false;
    }
    dragging_ = false;
    hover_btn_ = StatusBarButtonId::None;
    pressed_btn_ = StatusBarButtonId::None;
    UpdateTooltipForHover(StatusBarButtonId::None);
    ShowWindow(hwnd_, SW_HIDE);
    visible_ = false;
}

void FloatingStatusBarWindow::UpdateTooltipForHover(StatusBarButtonId btn) {
    if (!tooltip_hwnd_ || btn == tooltip_btn_) return;
    tooltip_btn_ = btn;
    const wchar_t* tip = L"";
    switch (btn) {
        case StatusBarButtonId::BrandGrip:
            tip = L"\u5353\u8F93\u5165\u6CD5 (\u62D6\u62FD\u79FB\u52A8 / \u70B9\u51FB\u6253\u5F00\u83DC\u5355)";
            break;
        case StatusBarButtonId::InputMode:
            tip = L"\u4E2D / \u82F1\u6587\u5207\u6362 (Shift)";
            break;
        case StatusBarButtonId::Charset:
            tip = L"\u7B80 / \u7E41\u4F53\u5207\u6362 (Ctrl+Shift+F)";
            break;
        case StatusBarButtonId::Punctuation:
            tip = L"\u4E2D / \u82F1\u6587\u6807\u70B9\u5207\u6362 (Ctrl+.)";
            break;
        case StatusBarButtonId::Screenshot:
            tip = L"\u622A\u56FE (\u4EFF\u5FAE\u4FE1)";
            break;
        case StatusBarButtonId::Preferences:
            tip = L"\u5353\u8F93\u5165\u6CD5\u504F\u597D\u8BBE\u7F6E";
            break;
        case StatusBarButtonId::UpdateAction:
            tip = L"\u65E0\u611F\u5347\u7EA7\u5230\u6700\u65B0\u7248\u672C";
            break;
        case StatusBarButtonId::None:
        default:
            tip = L"";
            break;
    }
    TOOLINFOW ti{};
    ti.cbSize = sizeof(ti);
    ti.hwnd = hwnd_;
    ti.uId = reinterpret_cast<UINT_PTR>(hwnd_);
    ti.lpszText = const_cast<wchar_t*>(tip);
    SendMessageW(tooltip_hwnd_, TTM_UPDATETIPTEXTW, 0, reinterpret_cast<LPARAM>(&ti));
}

void FloatingStatusBarWindow::PaintTarget(ID2D1RenderTarget* rt, const CandidatePalette& palette) {
    if (!rt) return;

    const D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(
        D2D1::RectF(0.5f, 0.5f, layout_.width - 0.5f, layout_.height - 0.5f),
        layout_.corner_radius,
        layout_.corner_radius
    );

    ID2D1SolidColorBrush* bg = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(palette.background), &bg)) && bg) {
        rt->FillRoundedRectangle(rr, bg);
        bg->Release();
    }
    ID2D1SolidColorBrush* border = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(palette.border), &border)) && border) {
        rt->DrawRoundedRectangle(rr, border, 1.0f);
        border->Release();
    }

    for (const auto& btn : layout_.buttons) {
        const bool is_hover = (btn.id == hover_btn_);
        const bool is_update = (btn.id == StatusBarButtonId::UpdateAction);
        const bool is_brand = (btn.id == StatusBarButtonId::BrandGrip);

        if (is_update) {
            ColorRgba pill_bg = state_.update_ready
                ? ColorRgba{30, 148, 86, 255}
                : palette.highlight_fill;
            if (is_hover) {
                pill_bg.r = static_cast<uint8_t>(std::min(255, pill_bg.r + 16));
                pill_bg.g = static_cast<uint8_t>(std::min(255, pill_bg.g + 16));
                pill_bg.b = static_cast<uint8_t>(std::min(255, pill_bg.b + 16));
            }
            if (state_.update_progress_pct >= 0 && state_.update_progress_pct <= 100 && !state_.update_ready) {
                ColorRgba track = ColorRgba{palette.highlight_fill.r, palette.highlight_fill.g, palette.highlight_fill.b, 48};
                ID2D1SolidColorBrush* tb = nullptr;
                if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(track), &tb)) && tb) {
                    rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(btn.rect.x, btn.rect.y, btn.rect.x + btn.rect.width, btn.rect.y + btn.rect.height), 6.0f, 6.0f), tb);
                    tb->Release();
                }
                const float frac = static_cast<float>(state_.update_progress_pct) / 100.0f;
                const float fw = std::max(4.0f, btn.rect.width * frac);
                ID2D1SolidColorBrush* fb = nullptr;
                if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(pill_bg), &fb)) && fb) {
                    rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(btn.rect.x, btn.rect.y, btn.rect.x + fw, btn.rect.y + btn.rect.height), 6.0f, 6.0f), fb);
                    fb->Release();
                }
            } else {
                ID2D1SolidColorBrush* ub = nullptr;
                if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(pill_bg), &ub)) && ub) {
                    rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(btn.rect.x, btn.rect.y, btn.rect.x + btn.rect.width, btn.rect.y + btn.rect.height), 6.0f, 6.0f), ub);
                    ub->Release();
                }
            }
            DrawStatusString(rt, dwrite_factory_, btn.label, btn.rect, 11.5f, true, palette.highlight_text);
            continue;
        }

        if (is_brand) {
            ColorRgba badge = palette.highlight_fill;
            if (is_hover) {
                badge.r = static_cast<uint8_t>(std::min(255, badge.r + 14));
                badge.g = static_cast<uint8_t>(std::min(255, badge.g + 14));
                badge.b = static_cast<uint8_t>(std::min(255, badge.b + 14));
            }
            ID2D1SolidColorBrush* bb = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(badge), &bb)) && bb) {
                rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(btn.rect.x, btn.rect.y, btn.rect.x + btn.rect.width, btn.rect.y + btn.rect.height), 6.0f, 6.0f), bb);
                bb->Release();
            }
            DrawStatusString(rt, dwrite_factory_, btn.label, btn.rect, 12.0f, true, palette.highlight_text);
            continue;
        }

        if (is_hover) {
            ColorRgba hover_bg = palette.badge_background;
            hover_bg.a = static_cast<uint8_t>(std::min(255, static_cast<int>(hover_bg.a) + 32));
            ID2D1SolidColorBrush* hb = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(ToD2D(hover_bg), &hb)) && hb) {
                rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(btn.rect.x, btn.rect.y, btn.rect.x + btn.rect.width, btn.rect.y + btn.rect.height), 6.0f, 6.0f), hb);
                hb->Release();
            }
        }

        const ColorRgba txt_color = btn.accent ? palette.highlight_fill : palette.primary_text;
        if (btn.id == StatusBarButtonId::Preferences) {
            DrawGearIcon(rt, btn.rect, txt_color);
        } else if (btn.id == StatusBarButtonId::Screenshot) {
            DrawScreenshotViewfinderIcon(rt, btn.rect, txt_color);
        } else {
            DrawStatusString(rt, dwrite_factory_, btn.label, btn.rect, 12.0f, btn.accent, txt_color);
        }
    }
}

StatusBarLayoutResult FloatingStatusBarWindow::ComputeDWriteLayout(const StatusBarVisualState& state) const {
    return ComputeStatusBarLayout(
        state,
        [this](const std::string& utf8, float fsz, bool bold, bool mono) {
            return MeasureStatusTextDip(dwrite_factory_, utf8, fsz, bold, mono);
        }
    );
}

void FloatingStatusBarWindow::RenderAndPresent(bool keep_current_position) {
    if (!hwnd_ || !EnsureD2D()) return;

    const UINT dpi = GetDpiForWindow(hwnd_);
    dpi_scale_ = dpi > 0 ? (static_cast<float>(dpi) / 96.0f) : 1.0f;

    layout_ = ComputeDWriteLayout(state_);

    const int32_t bar_px_w = std::max(1, static_cast<int32_t>(std::ceil(layout_.width * dpi_scale_)));
    const int32_t bar_px_h = std::max(1, static_cast<int32_t>(std::ceil(layout_.height * dpi_scale_)));
    const int32_t pad_left_px = static_cast<int32_t>(std::lround(kBarShadowPadLeft * dpi_scale_));
    const int32_t pad_top_px = static_cast<int32_t>(std::lround(kBarShadowPadTop * dpi_scale_));
    const int32_t pad_right_px = static_cast<int32_t>(std::lround(kBarShadowPadRight * dpi_scale_));
    const int32_t pad_bottom_px = static_cast<int32_t>(std::lround(kBarShadowPadBottom * dpi_scale_));

    const int32_t total_px_w = bar_px_w + pad_left_px + pad_right_px;
    const int32_t total_px_h = bar_px_h + pad_top_px + pad_bottom_px;

    int32_t wnd_x = 0;
    int32_t wnd_y = 0;
    if (keep_current_position) {
        RECT cur_rc{};
        GetWindowRect(hwnd_, &cur_rc);
        wnd_x = cur_rc.left;
        wnd_y = cur_rc.top;
    } else {
        POINT anchor{0, 0};
        if (config_.status_bar_x >= 0 && config_.status_bar_y >= 0) {
            anchor = POINT{config_.status_bar_x, config_.status_bar_y};
        } else {
            GetCursorPos(&anchor);
        }
        HMONITOR mon = MonitorFromPoint(anchor, MONITOR_DEFAULTTONEAREST);
        MONITORINFO mi{};
        mi.cbSize = sizeof(mi);
        GetMonitorInfoW(mon, &mi);
        const PixelRect work{mi.rcWork.left, mi.rcWork.top, mi.rcWork.right, mi.rcWork.bottom};
        const PixelRect bar_target = ClampStatusBarToWorkArea(bar_px_w, bar_px_h, config_.status_bar_x, config_.status_bar_y, work, dpi_scale_);
        wnd_x = bar_target.left - pad_left_px;
        wnd_y = bar_target.top - pad_top_px;
    }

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
        dc_target_->Clear(D2D1::ColorF(0, 0, 0, 0));
        dc_target_->SetTransform(D2D1::Matrix3x2F::Translation(kBarShadowPadLeft, kBarShadowPadTop));

        CandidateWindow::DrawSoftShadow(dc_target_, layout_.width, layout_.height, layout_.corner_radius);
        const CandidatePalette palette = GetCandidatePalette(config_.candidate_theme, IsWindowsSystemDarkMode());
        PaintTarget(dc_target_, palette);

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

LRESULT CALLBACK FloatingStatusBarWindow::WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<FloatingStatusBarWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) return self->HandleMessage(msg, wParam, lParam);
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT FloatingStatusBarWindow::HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;

        case WM_SETCURSOR:
            if (LOWORD(lParam) == HTCLIENT) {
                if (dragging_) {
                    SetCursor(LoadCursorW(nullptr, IDC_SIZEALL));
                } else if (hover_btn_ != StatusBarButtonId::None) {
                    SetCursor(LoadCursorW(nullptr, IDC_HAND));
                } else {
                    SetCursor(LoadCursorW(nullptr, IDC_ARROW));
                }
                return TRUE;
            }
            break;

        case WM_MOUSEMOVE: {
            if (mouse_captured_) {
                POINT cur{};
                GetCursorPos(&cur);
                const int dx = cur.x - drag_start_cursor_.x;
                const int dy = cur.y - drag_start_cursor_.y;
                if (!dragging_ && (std::abs(dx) > 4 || std::abs(dy) > 4)) {
                    dragging_ = true;
                }
                if (dragging_) {
                    const int32_t pad_left_px = static_cast<int32_t>(std::lround(kBarShadowPadLeft * dpi_scale_));
                    const int32_t pad_top_px = static_cast<int32_t>(std::lround(kBarShadowPadTop * dpi_scale_));
                    const int32_t bar_px_w = static_cast<int32_t>(std::ceil(layout_.width * dpi_scale_));
                    const int32_t bar_px_h = static_cast<int32_t>(std::ceil(layout_.height * dpi_scale_));
                    int nx = drag_start_wnd_.x + dx;
                    int ny = drag_start_wnd_.y + dy;

                    HMONITOR mon = MonitorFromPoint(cur, MONITOR_DEFAULTTONEAREST);
                    MONITORINFO mi{};
                    mi.cbSize = sizeof(mi);
                    GetMonitorInfoW(mon, &mi);
                    const int32_t bar_x = std::clamp<int32_t>(nx + pad_left_px, mi.rcWork.left, std::max<int32_t>(mi.rcWork.left, mi.rcWork.right - bar_px_w));
                    const int32_t bar_y = std::clamp<int32_t>(ny + pad_top_px, mi.rcWork.top, std::max<int32_t>(mi.rcWork.top, mi.rcWork.bottom - bar_px_h));

                    SetWindowPos(hwnd_, HWND_TOPMOST, bar_x - pad_left_px, bar_y - pad_top_px, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
                }
                return 0;
            }

            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kBarShadowPadLeft;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kBarShadowPadTop;
            const StatusBarButtonId next_hover = HitTestStatusBarLayout(layout_, dip_x, dip_y);
            UpdateTooltipForHover(next_hover);
            if (next_hover != hover_btn_) {
                hover_btn_ = next_hover;
                RenderAndPresent(true);
            }
            TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd_, 0};
            TrackMouseEvent(&tme);
            return 0;
        }

        case WM_MOUSELEAVE:
            UpdateTooltipForHover(StatusBarButtonId::None);
            if (!mouse_captured_ && hover_btn_ != StatusBarButtonId::None) {
                hover_btn_ = StatusBarButtonId::None;
                RenderAndPresent(true);
            }
            return 0;

        case WM_LBUTTONDOWN: {
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kBarShadowPadLeft;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kBarShadowPadTop;
            pressed_btn_ = HitTestStatusBarLayout(layout_, dip_x, dip_y);
            dragging_ = false;
            GetCursorPos(&drag_start_cursor_);
            RECT wr{};
            GetWindowRect(hwnd_, &wr);
            drag_start_wnd_ = POINT{wr.left, wr.top};
            SetCapture(hwnd_);
            mouse_captured_ = true;
            return 0;
        }

        case WM_LBUTTONUP: {
            // Snapshot state before ReleaseCapture: it synchronously delivers
            // WM_CAPTURECHANGED, which clears dragging_ and pressed_btn_.
            const bool was_dragging = dragging_;
            const StatusBarButtonId start_btn = pressed_btn_;
            dragging_ = false;
            pressed_btn_ = StatusBarButtonId::None;
            if (mouse_captured_) {
                mouse_captured_ = false;
                ReleaseCapture();
            }

            if (was_dragging) {
                RECT wr{};
                GetWindowRect(hwnd_, &wr);
                const int32_t bar_x = wr.left + static_cast<int32_t>(std::lround(kBarShadowPadLeft * dpi_scale_));
                const int32_t bar_y = wr.top + static_cast<int32_t>(std::lround(kBarShadowPadTop * dpi_scale_));
                config_.status_bar_x = bar_x;
                config_.status_bar_y = bar_y;
                if (callbacks_.on_position_saved) {
                    callbacks_.on_position_saved(bar_x, bar_y);
                }
            } else {
                const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kBarShadowPadLeft;
                const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kBarShadowPadTop;
                const StatusBarButtonId release_btn = HitTestStatusBarLayout(layout_, dip_x, dip_y);
                if (release_btn == StatusBarButtonId::BrandGrip && start_btn == StatusBarButtonId::BrandGrip) {
                    if (callbacks_.on_context_menu) {
                        POINT pt{};
                        GetCursorPos(&pt);
                        callbacks_.on_context_menu(pt);
                    }
                } else if (release_btn != StatusBarButtonId::None && release_btn == start_btn && callbacks_.on_button_clicked) {
                    callbacks_.on_button_clicked(release_btn);
                }
            }
            return 0;
        }

        case WM_CAPTURECHANGED:
            mouse_captured_ = false;
            dragging_ = false;
            pressed_btn_ = StatusBarButtonId::None;
            return 0;

        case WM_RBUTTONUP: {
            POINT pt{};
            GetCursorPos(&pt);
            if (callbacks_.on_context_menu) {
                callbacks_.on_context_menu(pt);
            }
            return 0;
        }

        default:
            return DefWindowProcW(hwnd_, msg, wParam, lParam);
    }
    return DefWindowProcW(hwnd_, msg, wParam, lParam);
}

} // namespace zhuo::win
