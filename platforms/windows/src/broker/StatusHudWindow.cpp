#include "StatusHudWindow.h"

#include <algorithm>
#include <cmath>

namespace zhuo::win {

namespace {
constexpr UINT_PTR kHudDismissTimerId = 101;
} // namespace

StatusHudWindow::~StatusHudWindow() {
    Destroy();
}

bool StatusHudWindow::Create(HINSTANCE hInstance) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = &StatusHudWindow::WndProc;
    wc.hInstance = hInstance;
    wc.lpszClassName = L"ZhuoStatusHudWnd";
    RegisterClassExW(&wc);

    hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED | WS_EX_TRANSPARENT,
        wc.lpszClassName,
        L"",
        WS_POPUP,
        0,
        0,
        64,
        36,
        nullptr,
        nullptr,
        hInstance,
        this
    );
    if (!hwnd_) return false;
    EnsureD2D();
    return true;
}

void StatusHudWindow::Destroy() {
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
}

bool StatusHudWindow::EnsureD2D() {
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

void StatusHudWindow::ShowBadge(const std::string& badge, const CaretRectDto& caret_rect, uint32_t duration_ms) {
    if (badge.empty()) return;
    Present(badge, caret_rect, false, duration_ms);
}

void StatusHudWindow::ShowBottomToast(const std::string& message, uint32_t duration_ms) {
    if (message.empty()) return;
    CaretRectDto invalid{};
    Present(message, invalid, true, duration_ms);
}

void StatusHudWindow::Hide() {
    if (!hwnd_) return;
    KillTimer(hwnd_, kHudDismissTimerId);
    ShowWindow(hwnd_, SW_HIDE);
}

void StatusHudWindow::Present(const std::string& text, const CaretRectDto& caret_rect, bool bottom_toast, uint32_t duration_ms) {
    if (!hwnd_ || !EnsureD2D()) return;

    POINT pt{caret_rect.valid ? caret_rect.left : 0, caret_rect.valid ? caret_rect.top : 0};
    if (!caret_rect.valid) {
        GetCursorPos(&pt);
    }
    HMONITOR mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(mon, &mi);

    const UINT dpi = GetDpiForWindow(hwnd_);
    const float scale = dpi > 0 ? (static_cast<float>(dpi) / 96.0f) : 1.0f;

    const std::wstring w = Utf8ToWide(text);
    IDWriteTextFormat* fmt = nullptr;
    float text_w = EstimateTextWidthDip(text, 14.0f, true, false);
    if (SUCCEEDED(dwrite_factory_->CreateTextFormat(
            L"Microsoft YaHei UI",
            nullptr,
            DWRITE_FONT_WEIGHT_BOLD,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            14.0f,
            L"zh-CN",
            &fmt)) && fmt) {
        fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
        fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
        IDWriteTextLayout* layout = nullptr;
        if (SUCCEEDED(dwrite_factory_->CreateTextLayout(w.c_str(), static_cast<UINT32>(w.size()), fmt, 800.0f, 60.0f, &layout)) && layout) {
            DWRITE_TEXT_METRICS m{};
            if (SUCCEEDED(layout->GetMetrics(&m))) {
                text_w = std::ceil(m.widthIncludingTrailingWhitespace);
            }
            layout->Release();
        }
    }

    const float dip_w = std::max(36.0f, text_w + 22.0f);
    const float dip_h = 30.0f;
    const int32_t px_w = static_cast<int32_t>(std::ceil(dip_w * scale));
    const int32_t px_h = static_cast<int32_t>(std::ceil(dip_h * scale));

    const PixelRect work{mi.rcWork.left, mi.rcWork.top, mi.rcWork.right, mi.rcWork.bottom};
    CaretRectDto anchor = caret_rect;
    if (bottom_toast) {
        anchor.valid = false;
    }
    const PixelRect target = ClampHudToWorkArea(px_w, px_h, anchor, work, scale);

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
        HGDIOBJ old = SelectObject(mem_dc, dib);
        RECT rc{0, 0, px_w, px_h};
        dc_target_->BindDC(mem_dc, &rc);
        dc_target_->SetDpi(96.0f * scale, 96.0f * scale);
        dc_target_->BeginDraw();
        dc_target_->Clear(D2D1::ColorF(0, 0, 0, 0));

        ID2D1SolidColorBrush* bg = nullptr;
        if (SUCCEEDED(dc_target_->CreateSolidColorBrush(D2D1::ColorF(0.0f, 0.44f, 0.85f, 0.94f), &bg)) && bg) {
            dc_target_->FillRoundedRectangle(
                D2D1::RoundedRect(D2D1::RectF(0.5f, 0.5f, dip_w - 0.5f, dip_h - 0.5f), 8.0f, 8.0f),
                bg
            );
            bg->Release();
        }
        ID2D1SolidColorBrush* fg = nullptr;
        if (fmt && SUCCEEDED(dc_target_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &fg)) && fg) {
            dc_target_->DrawTextW(w.c_str(), static_cast<UINT32>(w.size()), fmt, D2D1::RectF(0, 0, dip_w, dip_h), fg);
            fg->Release();
        }
        dc_target_->EndDraw();

        POINT dst{target.left, target.top};
        SIZE sz{px_w, px_h};
        POINT src{0, 0};
        BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        UpdateLayeredWindow(hwnd_, screen_dc, &dst, &sz, mem_dc, &src, 0, &bf, ULW_ALPHA);
        SelectObject(mem_dc, old);
    }
    if (fmt) fmt->Release();
    if (dib) DeleteObject(dib);
    if (mem_dc) DeleteDC(mem_dc);
    if (screen_dc) ReleaseDC(nullptr, screen_dc);

    SetWindowPos(hwnd_, HWND_TOPMOST, target.left, target.top, px_w, px_h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    SetTimer(hwnd_, kHudDismissTimerId, duration_ms, nullptr);
}

LRESULT CALLBACK StatusHudWindow::WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    if (msg == WM_TIMER && wParam == kHudDismissTimerId) {
        KillTimer(hwnd, kHudDismissTimerId);
        ShowWindow(hwnd, SW_HIDE);
        return 0;
    }
    if (msg == WM_MOUSEACTIVATE) {
        return MA_NOACTIVATE;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

} // namespace zhuo::win
