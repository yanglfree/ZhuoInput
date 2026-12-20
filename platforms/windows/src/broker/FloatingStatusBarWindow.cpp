#include "FloatingStatusBarWindow.h"

#include "CandidateWindow.h"

#include <dwmapi.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

namespace zhuo::win {

namespace {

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

    const DWORD corner = DWMWCP_ROUND;
    DwmSetWindowAttribute(hwnd_, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
    EnsureD2D();
    return true;
}

void FloatingStatusBarWindow::Destroy() {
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
    ShowWindow(hwnd_, SW_HIDE);
    visible_ = false;
}

void FloatingStatusBarWindow::PaintTarget(ID2D1RenderTarget* rt, const CandidatePalette& palette) {
    if (!rt) return;
    rt->Clear(D2D1::ColorF(0, 0, 0, 0));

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

        const ColorRgba txt_color = btn.accent ? palette.index_text : palette.primary_text;
        DrawStatusString(rt, dwrite_factory_, btn.label, btn.rect, 12.0f, btn.accent, txt_color);
    }
}

void FloatingStatusBarWindow::RenderAndPresent(bool keep_current_position) {
    if (!hwnd_ || !EnsureD2D()) return;

    const UINT dpi = GetDpiForWindow(hwnd_);
    dpi_scale_ = dpi > 0 ? (static_cast<float>(dpi) / 96.0f) : 1.0f;

    layout_ = ComputeStatusBarLayout(
        state_,
        [this](const std::string& utf8, float fsz, bool bold, bool mono) {
            return MeasureStatusTextDip(dwrite_factory_, utf8, fsz, bold, mono);
        }
    );

    const int32_t px_w = std::max(1, static_cast<int32_t>(std::ceil(layout_.width * dpi_scale_)));
    const int32_t px_h = std::max(1, static_cast<int32_t>(std::ceil(layout_.height * dpi_scale_)));

    PixelRect target{};
    if (keep_current_position) {
        RECT cur_rc{};
        GetWindowRect(hwnd_, &cur_rc);
        target = PixelRect{cur_rc.left, cur_rc.top, cur_rc.left + px_w, cur_rc.top + px_h};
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
        target = ClampStatusBarToWorkArea(px_w, px_h, config_.status_bar_x, config_.status_bar_y, work, dpi_scale_);
    }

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

        const CandidatePalette palette = GetCandidatePalette(config_.candidate_theme, IsWindowsSystemDarkMode());
        PaintTarget(dc_target_, palette);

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

        case WM_MOUSEMOVE: {
            if (mouse_captured_) {
                POINT cur{};
                GetCursorPos(&cur);
                const int dx = cur.x - drag_start_cursor_.x;
                const int dy = cur.y - drag_start_cursor_.y;
                if (!dragging_ && (std::abs(dx) > 4 || std::abs(dy) > 4 || pressed_btn_ == StatusBarButtonId::BrandGrip)) {
                    dragging_ = true;
                }
                if (dragging_) {
                    RECT cur_wr{};
                    GetWindowRect(hwnd_, &cur_wr);
                    const int w = cur_wr.right - cur_wr.left;
                    const int h = cur_wr.bottom - cur_wr.top;
                    int nx = drag_start_wnd_.x + dx;
                    int ny = drag_start_wnd_.y + dy;

                    HMONITOR mon = MonitorFromPoint(cur, MONITOR_DEFAULTTONEAREST);
                    MONITORINFO mi{};
                    mi.cbSize = sizeof(mi);
                    GetMonitorInfoW(mon, &mi);
                    nx = std::clamp<int>(nx, mi.rcWork.left, std::max<int>(mi.rcWork.left, mi.rcWork.right - w));
                    ny = std::clamp<int>(ny, mi.rcWork.top, std::max<int>(mi.rcWork.top, mi.rcWork.bottom - h));

                    SetWindowPos(hwnd_, HWND_TOPMOST, nx, ny, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
                }
                return 0;
            }

            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_;
            const StatusBarButtonId next_hover = HitTestStatusBarLayout(layout_, dip_x, dip_y);
            if (next_hover != hover_btn_) {
                hover_btn_ = next_hover;
                RenderAndPresent(true);
            }
            TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd_, 0};
            TrackMouseEvent(&tme);
            return 0;
        }

        case WM_MOUSELEAVE:
            if (!mouse_captured_ && hover_btn_ != StatusBarButtonId::None) {
                hover_btn_ = StatusBarButtonId::None;
                RenderAndPresent(true);
            }
            return 0;

        case WM_LBUTTONDOWN: {
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_;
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
                config_.status_bar_x = wr.left;
                config_.status_bar_y = wr.top;
                if (callbacks_.on_position_saved) {
                    callbacks_.on_position_saved(wr.left, wr.top);
                }
            } else {
                const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_;
                const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_;
                const StatusBarButtonId release_btn = HitTestStatusBarLayout(layout_, dip_x, dip_y);
                if (release_btn != StatusBarButtonId::None && release_btn == start_btn && callbacks_.on_button_clicked) {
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
}

} // namespace zhuo::win
