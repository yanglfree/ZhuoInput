#include "ScreenshotOverlay.h"

#include "ZhuoBrokerProtocol.h"

#include <commdlg.h>
#include <dwmapi.h>
#include <objbase.h>
#include <wincodec.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>

#ifndef MOD_NOREPEAT
#define MOD_NOREPEAT 0x4000
#endif
#ifndef DWMWA_EXTENDED_FRAME_BOUNDS
#define DWMWA_EXTENDED_FRAME_BOUNDS 9
#endif
#ifndef DWMWA_CLOAKED
#define DWMWA_CLOAKED 14
#endif

namespace zhuo::win {

namespace {

D2D1_COLOR_F RgbaToD2D(uint32_t rgba, float alpha_override = -1.0f) {
    const float r = ((rgba >> 24) & 0xFF) / 255.0f;
    const float g = ((rgba >> 16) & 0xFF) / 255.0f;
    const float b = ((rgba >> 8) & 0xFF) / 255.0f;
    const float a = alpha_override >= 0.0f ? alpha_override : ((rgba & 0xFF) / 255.0f);
    return D2D1::ColorF(r, g, b, a);
}

enum ToolbarActionId : int {
    ACT_TOOL_SELECT = 1,
    ACT_TOOL_RECT = 2,
    ACT_TOOL_ELLIPSE = 3,
    ACT_TOOL_ARROW = 4,
    ACT_TOOL_PEN = 5,
    ACT_TOOL_MOSAIC = 6,
    ACT_TOOL_TEXT = 7,
    ACT_UNDO = 10,
    ACT_SAVE = 11,
    ACT_COPY = 12,
    ACT_CANCEL = 13,
    ACT_CONFIRM = 14,
    ACT_COLOR_BASE = 100, // 100..107
};

void DrawAnnotationDirect2D(
    ID2D1RenderTarget* rt,
    IDWriteFactory* dwrite,
    const AnnotationItem& ann,
    const uint8_t* bgra_src,
    int32_t src_w,
    int32_t src_h,
    float offset_x,
    float offset_y
) {
    if (!rt) return;
    ID2D1SolidColorBrush* brush = nullptr;
    if (FAILED(rt->CreateSolidColorBrush(RgbaToD2D(ann.color_rgba), &brush)) || !brush) return;

    auto pt = [&](ScreenPointF p) {
        return D2D1::Point2F(p.x - offset_x, p.y - offset_y);
    };

    switch (ann.tool) {
        case AnnotationTool::Rect: {
            const D2D1_RECT_F r = D2D1::RectF(
                ann.bounds.x - offset_x,
                ann.bounds.y - offset_y,
                ann.bounds.Right() - offset_x,
                ann.bounds.Bottom() - offset_y
            );
            rt->DrawRectangle(r, brush, ann.stroke_width);
            break;
        }
        case AnnotationTool::Ellipse: {
            const float cx = (ann.bounds.x + ann.bounds.Right()) * 0.5f - offset_x;
            const float cy = (ann.bounds.y + ann.bounds.Bottom()) * 0.5f - offset_y;
            const D2D1_ELLIPSE el = D2D1::Ellipse(
                D2D1::Point2F(cx, cy),
                ann.bounds.width * 0.5f,
                ann.bounds.height * 0.5f
            );
            rt->DrawEllipse(el, brush, ann.stroke_width);
            break;
        }
        case AnnotationTool::Arrow: {
            const D2D1_POINT_2F p1 = pt(ann.start);
            const D2D1_POINT_2F p2 = pt(ann.end);
            rt->DrawLine(p1, p2, brush, ann.stroke_width);
            const float dx = p2.x - p1.x;
            const float dy = p2.y - p1.y;
            const float len = std::hypot(dx, dy);
            if (len > 4.0f) {
                const float angle = std::atan2(dy, dx);
                const float head = 10.0f + ann.stroke_width * 1.6f;
                const float wing = 0.45f;
                const D2D1_POINT_2F w1 = D2D1::Point2F(p2.x - head * std::cos(angle - wing), p2.y - head * std::sin(angle - wing));
                const D2D1_POINT_2F w2 = D2D1::Point2F(p2.x - head * std::cos(angle + wing), p2.y - head * std::sin(angle + wing));
                rt->DrawLine(p2, w1, brush, ann.stroke_width);
                rt->DrawLine(p2, w2, brush, ann.stroke_width);
            }
            break;
        }
        case AnnotationTool::Pen: {
            for (size_t i = 1; i < ann.points.size(); ++i) {
                rt->DrawLine(pt(ann.points[i - 1]), pt(ann.points[i]), brush, ann.stroke_width);
            }
            break;
        }
        case AnnotationTool::Mosaic: {
            const int block = std::max(8, static_cast<int>(ann.stroke_width * 3.0f));
            for (const auto& p : ann.points) {
                const int bx = (static_cast<int>(p.x) / block) * block;
                const int by = (static_cast<int>(p.y) / block) * block;
                for (int dy = -block; dy <= block; dy += block) {
                    for (int dx = -block; dx <= block; dx += block) {
                        const int sx = std::clamp(bx + dx, 0, std::max(0, src_w - 1));
                        const int sy = std::clamp(by + dy, 0, std::max(0, src_h - 1));
                        uint32_t rgb = 0x808080FFu;
                        if (bgra_src && src_w > 0 && src_h > 0) {
                            const size_t idx = (static_cast<size_t>(sy) * static_cast<size_t>(src_w) + static_cast<size_t>(sx)) * 4;
                            const uint8_t b = bgra_src[idx + 0];
                            const uint8_t g = bgra_src[idx + 1];
                            const uint8_t r = bgra_src[idx + 2];
                            rgb = (static_cast<uint32_t>(r) << 24) | (static_cast<uint32_t>(g) << 16) | (static_cast<uint32_t>(b) << 8) | 0xFFu;
                        }
                        ID2D1SolidColorBrush* mb = nullptr;
                        if (SUCCEEDED(rt->CreateSolidColorBrush(RgbaToD2D(rgb), &mb)) && mb) {
                            rt->FillRectangle(
                                D2D1::RectF(
                                    static_cast<float>(bx + dx) - offset_x,
                                    static_cast<float>(by + dy) - offset_y,
                                    static_cast<float>(bx + dx + block) - offset_x,
                                    static_cast<float>(by + dy + block) - offset_y
                                ),
                                mb
                            );
                            mb->Release();
                        }
                    }
                }
            }
            break;
        }
        case AnnotationTool::Text: {
            if (dwrite && !ann.text.empty()) {
                const std::wstring w = Utf8ToWide(ann.text);
                IDWriteTextFormat* fmt = nullptr;
                const float fsz = 14.0f + ann.stroke_width * 1.5f;
                if (SUCCEEDED(dwrite->CreateTextFormat(L"Microsoft YaHei UI", nullptr, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, fsz, L"zh-CN", &fmt)) && fmt) {
                    rt->DrawTextW(
                        w.c_str(),
                        static_cast<UINT32>(w.size()),
                        fmt,
                        D2D1::RectF(ann.start.x - offset_x, ann.start.y - offset_y, ann.start.x - offset_x + 800.0f, ann.start.y - offset_y + 200.0f),
                        brush
                    );
                    fmt->Release();
                }
            }
            break;
        }
        default:
            break;
    }

    brush->Release();
}

} // namespace

bool EncodeBgraBufferToPng(const uint8_t* bgra, uint32_t width, uint32_t height, std::vector<uint8_t>& out_png) {
    out_png.clear();
    if (!bgra || width == 0 || height == 0) return false;

    IWICImagingFactory* wic = nullptr;
    HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_IWICImagingFactory, reinterpret_cast<void**>(&wic));
    if (FAILED(hr) || !wic) return false;

    IStream* stream = nullptr;
    hr = CreateStreamOnHGlobal(nullptr, TRUE, &stream);
    if (SUCCEEDED(hr) && stream) {
        IWICBitmapEncoder* encoder = nullptr;
        hr = wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder);
        if (SUCCEEDED(hr) && encoder) {
            hr = encoder->Initialize(stream, WICBitmapEncoderNoCache);
            IWICBitmapFrameEncode* frame = nullptr;
            if (SUCCEEDED(hr)) hr = encoder->CreateNewFrame(&frame, nullptr);
            if (SUCCEEDED(hr) && frame) {
                hr = frame->Initialize(nullptr);
                if (SUCCEEDED(hr)) hr = frame->SetSize(width, height);
                WICPixelFormatGUID pf = GUID_WICPixelFormat32bppBGRA;
                if (SUCCEEDED(hr)) hr = frame->SetPixelFormat(&pf);
                if (SUCCEEDED(hr)) {
                    const UINT stride = width * 4;
                    const UINT buf_sz = stride * height;
                    hr = frame->WritePixels(height, stride, buf_sz, const_cast<BYTE*>(bgra));
                }
                if (SUCCEEDED(hr)) hr = frame->Commit();
                if (SUCCEEDED(hr)) hr = encoder->Commit();
                frame->Release();
            }
            encoder->Release();
        }

        if (SUCCEEDED(hr)) {
            STATSTG stat{};
            if (SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME)) && stat.cbSize.QuadPart > 0) {
                LARGE_INTEGER zero{};
                stream->Seek(zero, STREAM_SEEK_SET, nullptr);
                out_png.resize(static_cast<size_t>(stat.cbSize.QuadPart));
                ULONG read_bytes = 0;
                stream->Read(out_png.data(), static_cast<ULONG>(out_png.size()), &read_bytes);
                out_png.resize(read_bytes);
            }
        }
        stream->Release();
    }
    wic->Release();
    return !out_png.empty();
}

ScreenshotOverlay::~ScreenshotOverlay() {
    Shutdown();
}

bool ScreenshotOverlay::Initialize(HINSTANCE hInstance, HWND hotkey_host_hwnd, Callbacks callbacks) {
    hinstance_ = hInstance;
    hotkey_host_hwnd_ = hotkey_host_hwnd;
    callbacks_ = std::move(callbacks);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS;
    wc.lpfnWndProc = &ScreenshotOverlay::WndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_CROSS);
    wc.lpszClassName = L"ZhuoScreenshotOverlayWnd";
    RegisterClassExW(&wc);
    return true;
}

void ScreenshotOverlay::Shutdown() {
    CancelCapture();
    if (hotkey_registered_ && hotkey_host_hwnd_) {
        UnregisterHotKey(hotkey_host_hwnd_, static_cast<int>(hotkey_id_));
        hotkey_registered_ = false;
    }
    if (dwrite_factory_) {
        dwrite_factory_->Release();
        dwrite_factory_ = nullptr;
    }
    if (d2d_factory_) {
        d2d_factory_->Release();
        d2d_factory_ = nullptr;
    }
}

void ScreenshotOverlay::ApplyHotkeyConfig(const WinAppConfig& cfg) {
    config_ = cfg;
    if (!hotkey_host_hwnd_) return;

    if (hotkey_registered_) {
        UnregisterHotKey(hotkey_host_hwnd_, static_cast<int>(hotkey_id_));
        hotkey_registered_ = false;
    }
    effective_hotkey_ = ScreenshotHotkeySpec{};
    registration_warning_.clear();

    if (!cfg.screenshot_enabled) {
        return;
    }

    const ScreenshotHotkeySpec configured{cfg.screenshot_vk, cfg.screenshot_modifiers};
    const ScreenshotHotkeySpec def_spec{0x41, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT};

    if (configured == def_spec) {
        for (const auto& candidate : GetDefaultScreenshotHotkeyFallbacks()) {
            if (RegisterHotKey(hotkey_host_hwnd_, static_cast<int>(hotkey_id_), candidate.modifiers | MOD_NOREPEAT, candidate.vk)) {
                hotkey_registered_ = true;
                effective_hotkey_ = candidate;
                if (!(candidate == configured)) {
                    registration_warning_ = "\u9ED8\u8BA4\u5FEB\u6377\u952E\u88AB\u5360\u7528\uFF0C\u5DF2\u81EA\u52A8\u5207\u6362\u4E3A " + FormatScreenshotHotkey(candidate);
                }
                return;
            }
        }
        registration_warning_ = "\u622A\u56FE\u5FEB\u6377\u952E\u6CE8\u518C\u5931\u8D25\uFF0C\u53EF\u80FD\u88AB\u5176\u4ED6\u5E94\u7528\u5360\u7528";
    } else {
        if (RegisterHotKey(hotkey_host_hwnd_, static_cast<int>(hotkey_id_), configured.modifiers | MOD_NOREPEAT, configured.vk)) {
            hotkey_registered_ = true;
            effective_hotkey_ = configured;
        } else {
            registration_warning_ = "\u5FEB\u6377\u952E " + FormatScreenshotHotkey(configured) + " \u5DF2\u88AB\u5360\u7528";
        }
    }
}

std::string ScreenshotOverlay::EffectiveHotkeyString() const {
    if (!hotkey_registered_) return {};
    return FormatScreenshotHotkey(effective_hotkey_);
}

bool ScreenshotOverlay::EnsureD2D() {
    if (!d2d_factory_) {
        if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &d2d_factory_))) return false;
    }
    if (!dwrite_factory_) {
        if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown**>(&dwrite_factory_)))) return false;
    }
    return true;
}

bool ScreenshotOverlay::CaptureVirtualDesktop() {
    vscreen_x_ = GetSystemMetrics(SM_XVIRTUALSCREEN);
    vscreen_y_ = GetSystemMetrics(SM_YVIRTUALSCREEN);
    vscreen_w_ = GetSystemMetrics(SM_CXVIRTUALSCREEN);
    vscreen_h_ = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if (vscreen_w_ <= 0 || vscreen_h_ <= 0) return false;

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = vscreen_w_;
    bmi.bmiHeader.biHeight = -vscreen_h_;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    HDC screen_dc = GetDC(nullptr);
    capture_dc_ = CreateCompatibleDC(screen_dc);
    void* bits = nullptr;
    capture_bmp_ = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    bool ok = false;
    if (capture_dc_ && capture_bmp_ && bits) {
        capture_bits_ = static_cast<uint8_t*>(bits);
        HGDIOBJ old = SelectObject(capture_dc_, capture_bmp_);
        ok = BitBlt(capture_dc_, 0, 0, vscreen_w_, vscreen_h_, screen_dc, vscreen_x_, vscreen_y_, SRCCOPY | CAPTUREBLT) == TRUE;
        SelectObject(capture_dc_, old);
        if (ok) {
            // Ensure alpha = 255 for all captured pixels
            const size_t px_count = static_cast<size_t>(vscreen_w_) * static_cast<size_t>(vscreen_h_);
            auto* px = reinterpret_cast<uint32_t*>(capture_bits_);
            for (size_t i = 0; i < px_count; ++i) {
                px[i] |= 0xFF000000u;
            }
        }
    }
    if (screen_dc) ReleaseDC(nullptr, screen_dc);
    return ok;
}

void ScreenshotOverlay::EnumerateVisibleWindows() {
    window_rects_.clear();
    struct EnumCtx {
        DWORD self_pid;
        int32_t vx;
        int32_t vy;
        int32_t vw;
        int32_t vh;
        std::vector<ScreenRectF>* out;
    } ctx{GetCurrentProcessId(), vscreen_x_, vscreen_y_, vscreen_w_, vscreen_h_, &window_rects_};

    EnumWindows(
        [](HWND hwnd, LPARAM lp) -> BOOL {
            auto* c = reinterpret_cast<EnumCtx*>(lp);
            if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return TRUE;
            DWORD pid = 0;
            GetWindowThreadProcessId(hwnd, &pid);
            if (pid == c->self_pid) return TRUE;
            DWORD cloaked = 0;
            if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked != 0) {
                return TRUE;
            }
            RECT rc{};
            if (FAILED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &rc, sizeof(rc)))) {
                if (!GetWindowRect(hwnd, &rc)) return TRUE;
            }
            const float x = static_cast<float>(rc.left - c->vx);
            const float y = static_cast<float>(rc.top - c->vy);
            const float w = static_cast<float>(rc.right - rc.left);
            const float h = static_cast<float>(rc.bottom - rc.top);
            if (w >= 24.0f && h >= 24.0f) {
                const ScreenRectF bounds{0.0f, 0.0f, static_cast<float>(c->vw), static_cast<float>(c->vh)};
                const ScreenRectF clamped = ScreenshotSelection::ClampToBounds(ScreenRectF{x, y, w, h}, bounds);
                if (!clamped.IsEmpty()) {
                    c->out->push_back(clamped);
                }
            }
            return TRUE;
        },
        reinterpret_cast<LPARAM>(&ctx)
    );
}

void ScreenshotOverlay::ReleaseCaptureBuffers() {
    if (text_edit_hwnd_) {
        DestroyWindow(text_edit_hwnd_);
        text_edit_hwnd_ = nullptr;
    }
    if (screen_bitmap_) {
        screen_bitmap_->Release();
        screen_bitmap_ = nullptr;
    }
    if (rt_) {
        rt_->Release();
        rt_ = nullptr;
    }
    if (overlay_hwnd_) {
        DestroyWindow(overlay_hwnd_);
        overlay_hwnd_ = nullptr;
    }
    if (capture_bmp_) {
        DeleteObject(capture_bmp_);
        capture_bmp_ = nullptr;
    }
    if (capture_dc_) {
        DeleteDC(capture_dc_);
        capture_dc_ = nullptr;
    }
    capture_bits_ = nullptr;
    window_rects_.clear();
    hovered_window_ = ScreenRectF{};
    doc_.ClearSelection();
    drag_mode_ = DragMode::None;
    active_tool_ = AnnotationTool::Select;
}

void ScreenshotOverlay::BeginCapture(const WinAppConfig& cfg) {
    if (capturing_) return;
    config_ = cfg;
    active_color_rgba_ = ParseHexRgbColor(cfg.screenshot_ink_color);
    active_stroke_width_ = static_cast<float>(std::clamp(cfg.screenshot_ink_width, 2.0, 7.0));

    if (callbacks_.on_before_capture) {
        callbacks_.on_before_capture();
    }
    Sleep(110);

    if (!EnsureD2D() || !CaptureVirtualDesktop()) {
        ReleaseCaptureBuffers();
        return;
    }
    if (cfg.screenshot_highlight_windows) {
        EnumerateVisibleWindows();
    }

    capturing_ = true;
    overlay_hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
        L"ZhuoScreenshotOverlayWnd",
        L"ZhuoScreenshot",
        WS_POPUP | WS_VISIBLE,
        vscreen_x_,
        vscreen_y_,
        vscreen_w_,
        vscreen_h_,
        nullptr,
        nullptr,
        hinstance_,
        this
    );
    if (!overlay_hwnd_) {
        CancelCapture();
        return;
    }
    SetForegroundWindow(overlay_hwnd_);
    SetFocus(overlay_hwnd_);
    InvalidateRect(overlay_hwnd_, nullptr, FALSE);
}

void ScreenshotOverlay::CancelCapture() {
    capturing_ = false;
    ReleaseCaptureBuffers();
}

void ScreenshotOverlay::BuildToolbarLayout(std::vector<ToolbarButton>& out_buttons) const {
    out_buttons.clear();
    const ScreenRectF sel = doc_.Selection();
    if (sel.IsEmpty()) return;

    const float btn_w = 34.0f;
    const float btn_h = 28.0f;
    const float gap = 4.0f;
    const struct {
        int id;
        const char* lbl;
        AnnotationTool tool;
    } items[] = {
        {ACT_TOOL_SELECT, "\xE9\x80\x89", AnnotationTool::Select},
        {ACT_TOOL_RECT, "\xE6\x96\xB9", AnnotationTool::Rect},
        {ACT_TOOL_ELLIPSE, "\xE5\x9C\x86", AnnotationTool::Ellipse},
        {ACT_TOOL_ARROW, "\xE7\xAE\xAD", AnnotationTool::Arrow},
        {ACT_TOOL_PEN, "\xE7\xAC\x94", AnnotationTool::Pen},
        {ACT_TOOL_MOSAIC, "\xE7\xA0\x81", AnnotationTool::Mosaic},
        {ACT_TOOL_TEXT, "A", AnnotationTool::Text},
        {ACT_UNDO, "\xE6\x92\xA4", AnnotationTool::Select},
        {ACT_SAVE, "\xE5\xAD\x98", AnnotationTool::Select},
        {ACT_COPY, "\xE5\xA4\x8D", AnnotationTool::Select},
        {ACT_CANCEL, "\xE2\x9C\x95", AnnotationTool::Select},
        {ACT_CONFIRM, "\xE2\x9C\x93", AnnotationTool::Select},
    };
    const int count = static_cast<int>(sizeof(items) / sizeof(items[0]));
    const float total_w = count * btn_w + (count - 1) * gap + 12.0f;
    float bx = std::clamp(sel.Right() - total_w, 8.0f, std::max(8.0f, static_cast<float>(vscreen_w_) - total_w - 8.0f));
    float by = sel.Bottom() + 8.0f;
    if (by + btn_h + 12.0f > static_cast<float>(vscreen_h_)) {
        by = std::max(8.0f, sel.y - btn_h - 12.0f);
    }

    float cx = bx + 6.0f;
    for (const auto& it : items) {
        const bool is_tool = (it.id >= ACT_TOOL_SELECT && it.id <= ACT_TOOL_TEXT);
        out_buttons.push_back(ToolbarButton{
            ScreenRectF{cx, by + 4.0f, btn_w, btn_h},
            it.lbl,
            it.id,
            is_tool && active_tool_ == it.tool
        });
        cx += btn_w + gap;
    }
}

void ScreenshotOverlay::Render() {
    if (!overlay_hwnd_ || !d2d_factory_ || !capture_bits_) return;
    if (!rt_) {
        D2D1_SIZE_U sz = D2D1::SizeU(static_cast<UINT32>(vscreen_w_), static_cast<UINT32>(vscreen_h_));
        D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties();
        props.dpiX = 96.0f;
        props.dpiY = 96.0f;
        if (FAILED(d2d_factory_->CreateHwndRenderTarget(props, D2D1::HwndRenderTargetProperties(overlay_hwnd_, sz), &rt_))) {
            return;
        }
    }
    if (!screen_bitmap_) {
        D2D1_BITMAP_PROPERTIES bprops = D2D1::BitmapProperties(
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f,
            96.0f
        );
        rt_->CreateBitmap(
            D2D1::SizeU(static_cast<UINT32>(vscreen_w_), static_cast<UINT32>(vscreen_h_)),
            capture_bits_,
            static_cast<UINT32>(vscreen_w_ * 4),
            &bprops,
            &screen_bitmap_
        );
    }
    if (!rt_ || !screen_bitmap_) return;

    rt_->BeginDraw();
    const D2D1_RECT_F full_rc = D2D1::RectF(0.0f, 0.0f, static_cast<float>(vscreen_w_), static_cast<float>(vscreen_h_));
    rt_->DrawBitmap(screen_bitmap_, full_rc);

    // 46% dim mask
    ID2D1SolidColorBrush* dim_brush = nullptr;
    if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.46f), &dim_brush)) && dim_brush) {
        rt_->FillRectangle(full_rc, dim_brush);
        dim_brush->Release();
    }

    const ScreenRectF active_rect = !doc_.Selection().IsEmpty() ? doc_.Selection() : hovered_window_;
    if (!active_rect.IsEmpty()) {
        const D2D1_RECT_F sel_rc = D2D1::RectF(active_rect.x, active_rect.y, active_rect.Right(), active_rect.Bottom());
        rt_->PushAxisAlignedClip(sel_rc, D2D1_ANTIALIAS_MODE_ALIASED);
        rt_->DrawBitmap(screen_bitmap_, full_rc);
        for (const auto& ann : doc_.Annotations()) {
            DrawAnnotationDirect2D(rt_, dwrite_factory_, ann, capture_bits_, vscreen_w_, vscreen_h_, 0.0f, 0.0f);
        }
        if (drag_mode_ == DragMode::DrawingAnnotation) {
            DrawAnnotationDirect2D(rt_, dwrite_factory_, draft_annotation_, capture_bits_, vscreen_w_, vscreen_h_, 0.0f, 0.0f);
        }
        rt_->PopAxisAlignedClip();

        ID2D1SolidColorBrush* accent = nullptr;
        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.10f, 0.52f, 0.96f, 1.0f), &accent)) && accent) {
            rt_->DrawRectangle(sel_rc, accent, 2.0f);
            if (!doc_.Selection().IsEmpty()) {
                ID2D1SolidColorBrush* white = nullptr;
                rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &white);
                const float hx[3] = {active_rect.x, active_rect.x + active_rect.width * 0.5f, active_rect.Right()};
                const float hy[3] = {active_rect.y, active_rect.y + active_rect.height * 0.5f, active_rect.Bottom()};
                for (int iy = 0; iy < 3; ++iy) {
                    for (int ix = 0; ix < 3; ++ix) {
                        if (ix == 1 && iy == 1) continue;
                        const D2D1_RECT_F hr = D2D1::RectF(hx[ix] - 4.0f, hy[iy] - 4.0f, hx[ix] + 4.0f, hy[iy] + 4.0f);
                        if (white) rt_->FillRectangle(hr, white);
                        rt_->DrawRectangle(hr, accent, 1.5f);
                    }
                }
                if (white) white->Release();
            }
            accent->Release();
        }

        // Size badge above selection
        if (dwrite_factory_) {
            const std::wstring size_w = Utf8ToWide(ScreenshotSelection::FormatSizeLabel(active_rect));
            const float by = active_rect.y >= 26.0f ? (active_rect.y - 24.0f) : (active_rect.y + 6.0f);
            const D2D1_RECT_F badge_rc = D2D1::RectF(active_rect.x, by, active_rect.x + 92.0f, by + 20.0f);
            ID2D1SolidColorBrush* bbg = nullptr;
            ID2D1SolidColorBrush* bfg = nullptr;
            if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.08f, 0.09f, 0.12f, 0.85f), &bbg)) && bbg) {
                rt_->FillRoundedRectangle(D2D1::RoundedRect(badge_rc, 4.0f, 4.0f), bbg);
                bbg->Release();
            }
            IDWriteTextFormat* fmt = nullptr;
            if (SUCCEEDED(dwrite_factory_->CreateTextFormat(L"Microsoft YaHei UI", nullptr, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 11.0f, L"zh-CN", &fmt)) && fmt) {
                fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
                fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &bfg)) && bfg) {
                    rt_->DrawTextW(size_w.c_str(), static_cast<UINT32>(size_w.size()), fmt, badge_rc, bfg);
                    bfg->Release();
                }
                fmt->Release();
            }
        }
    }

    // Floating toolbar
    if (!doc_.Selection().IsEmpty() && drag_mode_ != DragMode::CreatingSelection) {
        std::vector<ToolbarButton> buttons;
        BuildToolbarLayout(buttons);
        if (!buttons.empty()) {
            const ScreenRectF first = buttons.front().rect;
            const ScreenRectF last = buttons.back().rect;
            const D2D1_ROUNDED_RECT bar_rr = D2D1::RoundedRect(
                D2D1::RectF(first.x - 6.0f, first.y - 4.0f, last.Right() + 6.0f, last.Bottom() + 4.0f),
                8.0f,
                8.0f
            );
            ID2D1SolidColorBrush* bar_bg = nullptr;
            if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.13f, 0.14f, 0.17f, 0.94f), &bar_bg)) && bar_bg) {
                rt_->FillRoundedRectangle(bar_rr, bar_bg);
                bar_bg->Release();
            }
            IDWriteTextFormat* fmt = nullptr;
            if (dwrite_factory_) {
                dwrite_factory_->CreateTextFormat(L"Microsoft YaHei UI", nullptr, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 12.0f, L"zh-CN", &fmt);
                if (fmt) {
                    fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
                    fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                }
            }
            for (const auto& btn : buttons) {
                const D2D1_RECT_F br = D2D1::RectF(btn.rect.x, btn.rect.y, btn.rect.Right(), btn.rect.Bottom());
                if (btn.active || btn.action_id == ACT_CONFIRM) {
                    ID2D1SolidColorBrush* ab = nullptr;
                    const D2D1_COLOR_F col = btn.action_id == ACT_CONFIRM
                        ? D2D1::ColorF(0.16f, 0.68f, 0.36f, 1.0f)
                        : D2D1::ColorF(0.10f, 0.52f, 0.96f, 1.0f);
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(col, &ab)) && ab) {
                        rt_->FillRoundedRectangle(D2D1::RoundedRect(br, 5.0f, 5.0f), ab);
                        ab->Release();
                    }
                }
                if (fmt) {
                    ID2D1SolidColorBrush* fg = nullptr;
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &fg)) && fg) {
                        const std::wstring wl = Utf8ToWide(btn.label);
                        rt_->DrawTextW(wl.c_str(), static_cast<UINT32>(wl.size()), fmt, br, fg);
                        fg->Release();
                    }
                }
            }
            if (fmt) fmt->Release();
        }
    }

    if (FAILED(rt_->EndDraw())) {
        screen_bitmap_->Release();
        screen_bitmap_ = nullptr;
        rt_->Release();
        rt_ = nullptr;
    }
}

void ScreenshotOverlay::CommitTextEditor() {
    if (!text_edit_hwnd_) return;
    const int len = GetWindowTextLengthW(text_edit_hwnd_);
    if (len > 0) {
        std::wstring w(static_cast<size_t>(len) + 1, L'\0');
        GetWindowTextW(text_edit_hwnd_, w.data(), len + 1);
        w.resize(static_cast<size_t>(len));
        AnnotationItem item;
        item.tool = AnnotationTool::Text;
        item.color_rgba = active_color_rgba_;
        item.stroke_width = active_stroke_width_;
        item.start = text_edit_pos_;
        item.text = WideToUtf8(w);
        doc_.AddAnnotation(std::move(item));
    }
    DestroyWindow(text_edit_hwnd_);
    text_edit_hwnd_ = nullptr;
    SetFocus(overlay_hwnd_);
}

bool ScreenshotOverlay::ComposeCroppedSelection(std::vector<uint8_t>& out_bgra, uint32_t& out_w, uint32_t& out_h) {
    const ScreenRectF sel = doc_.Selection();
    if (sel.IsEmpty() || !capture_bits_) return false;

    const int32_t sx = std::clamp(static_cast<int32_t>(std::lround(sel.x)), 0, vscreen_w_ - 1);
    const int32_t sy = std::clamp(static_cast<int32_t>(std::lround(sel.y)), 0, vscreen_h_ - 1);
    const int32_t sw = std::clamp(static_cast<int32_t>(std::lround(sel.width)), 1, vscreen_w_ - sx);
    const int32_t sh = std::clamp(static_cast<int32_t>(std::lround(sel.height)), 1, vscreen_h_ - sy);
    out_w = static_cast<uint32_t>(sw);
    out_h = static_cast<uint32_t>(sh);

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = sw;
    bmi.bmiHeader.biHeight = -sh;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen_dc = GetDC(nullptr);
    HDC mem_dc = CreateCompatibleDC(screen_dc);
    HBITMAP dib = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    bool ok = false;

    if (mem_dc && dib && bits) {
        HGDIOBJ old = SelectObject(mem_dc, dib);
        BitBlt(mem_dc, 0, 0, sw, sh, capture_dc_, sx, sy, SRCCOPY);

        ID2D1DCRenderTarget* dc_rt = nullptr;
        D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
            D2D1_RENDER_TARGET_TYPE_DEFAULT,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f,
            96.0f
        );
        if (d2d_factory_ && SUCCEEDED(d2d_factory_->CreateDCRenderTarget(&props, &dc_rt)) && dc_rt) {
            RECT rc{0, 0, sw, sh};
            dc_rt->BindDC(mem_dc, &rc);
            dc_rt->BeginDraw();
            for (const auto& ann : doc_.Annotations()) {
                DrawAnnotationDirect2D(
                    dc_rt,
                    dwrite_factory_,
                    ann,
                    capture_bits_,
                    vscreen_w_,
                    vscreen_h_,
                    static_cast<float>(sx),
                    static_cast<float>(sy)
                );
            }
            dc_rt->EndDraw();
            dc_rt->Release();
        }

        const size_t byte_len = static_cast<size_t>(sw) * static_cast<size_t>(sh) * 4;
        out_bgra.resize(byte_len);
        std::memcpy(out_bgra.data(), bits, byte_len);
        for (size_t i = 3; i < byte_len; i += 4) {
            out_bgra[i] = 255;
        }
        SelectObject(mem_dc, old);
        ok = true;
    }

    if (dib) DeleteObject(dib);
    if (mem_dc) DeleteDC(mem_dc);
    if (screen_dc) ReleaseDC(nullptr, screen_dc);
    return ok;
}

bool ScreenshotOverlay::CopyBitmapAndPngToClipboard(const uint8_t* bgra, uint32_t w, uint32_t h, const std::vector<uint8_t>& png) {
    if (!bgra || w == 0 || h == 0) return false;
    if (!OpenClipboard(nullptr)) return false;
    EmptyClipboard();

    // 1) CF_DIBV5 for universal Windows paste compatibility
    const size_t px_bytes = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
    HGLOBAL hdib = GlobalAlloc(GMEM_MOVEABLE, sizeof(BITMAPV5HEADER) + px_bytes);
    if (hdib) {
        auto* hdr = static_cast<BITMAPV5HEADER*>(GlobalLock(hdib));
        if (hdr) {
            std::memset(hdr, 0, sizeof(BITMAPV5HEADER));
            hdr->bV5Size = sizeof(BITMAPV5HEADER);
            hdr->bV5Width = static_cast<LONG>(w);
            hdr->bV5Height = -static_cast<LONG>(h); // top-down
            hdr->bV5Planes = 1;
            hdr->bV5BitCount = 32;
            hdr->bV5Compression = BI_BITFIELDS;
            hdr->bV5RedMask = 0x00FF0000u;
            hdr->bV5GreenMask = 0x0000FF00u;
            hdr->bV5BlueMask = 0x000000FFu;
            hdr->bV5AlphaMask = 0xFF000000u;
            std::memcpy(reinterpret_cast<uint8_t*>(hdr) + sizeof(BITMAPV5HEADER), bgra, px_bytes);
            GlobalUnlock(hdib);
            SetClipboardData(CF_DIBV5, hdib);
        } else {
            GlobalFree(hdib);
        }
    }

    // 2) Registered "PNG" clipboard format
    if (!png.empty()) {
        const UINT png_fmt = RegisterClipboardFormatW(L"PNG");
        if (png_fmt != 0) {
            HGLOBAL hpng = GlobalAlloc(GMEM_MOVEABLE, png.size());
            if (hpng) {
                void* p = GlobalLock(hpng);
                if (p) {
                    std::memcpy(p, png.data(), png.size());
                    GlobalUnlock(hpng);
                    SetClipboardData(png_fmt, hpng);
                } else {
                    GlobalFree(hpng);
                }
            }
        }
    }

    CloseClipboard();
    return true;
}

bool ScreenshotOverlay::SavePngDialog(const std::vector<uint8_t>& png) {
    if (png.empty()) return false;
    SYSTEMTIME st{};
    GetLocalTime(&st);
    wchar_t name_buf[MAX_PATH * 2]{};
    std::swprintf(
        name_buf,
        sizeof(name_buf) / sizeof(name_buf[0]),
        L"ZhuoShot_%04u%02u%02u_%02u%02u%02u.png",
        st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond
    );

    OPENFILENAMEW ofn{};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = overlay_hwnd_;
    ofn.lpstrFilter = L"PNG \u56FE\u7247 (*.png)\0*.png\0";
    ofn.lpstrFile = name_buf;
    ofn.nMaxFile = static_cast<DWORD>(sizeof(name_buf) / sizeof(name_buf[0]));
    ofn.lpstrDefExt = L"png";
    ofn.Flags = OFN_OVERWRITEPROMPT;
    if (!GetSaveFileNameW(&ofn)) return false;

    std::ofstream out(WideToUtf8(name_buf), std::ios::binary | std::ios::trunc);
    if (!out) return false;
    out.write(reinterpret_cast<const char*>(png.data()), static_cast<std::streamsize>(png.size()));
    return static_cast<bool>(out);
}

void ScreenshotOverlay::FinishCapture(bool save_to_file) {
    CommitTextEditor();
    std::vector<uint8_t> bgra;
    uint32_t w = 0, h = 0;
    std::vector<uint8_t> png;
    std::string toast;

    if (ComposeCroppedSelection(bgra, w, h)) {
        EncodeBgraBufferToPng(bgra.data(), w, h, png);
        if (save_to_file) {
            if (SavePngDialog(png)) {
                toast = "\u5DF2\u4FDD\u5B58\u622A\u56FE";
            }
        } else {
            if (CopyBitmapAndPngToClipboard(bgra.data(), w, h, png)) {
                if (config_.screenshot_play_sound) {
                    MessageBeep(MB_OK);
                }
                toast = "\u5DF2\u590D\u5236\u622A\u56FE\u5230\u526A\u8D34\u677F";
            }
        }
    }

    CancelCapture();
    if (!toast.empty() && callbacks_.on_toast) {
        callbacks_.on_toast(toast);
    }
}

LRESULT CALLBACK ScreenshotOverlay::WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<ScreenshotOverlay*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) return self->HandleMessage(msg, wParam, lParam);
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT ScreenshotOverlay::HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam) {
    const ScreenRectF screen_bounds{0.0f, 0.0f, static_cast<float>(vscreen_w_), static_cast<float>(vscreen_h_)};

    switch (msg) {
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            BeginPaint(overlay_hwnd_, &ps);
            Render();
            EndPaint(overlay_hwnd_, &ps);
            return 0;
        }

        case WM_RBUTTONUP:
            CancelCapture();
            return 0;

        case WM_KEYDOWN: {
            const uint32_t vk = static_cast<uint32_t>(wParam);
            const bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
            if (vk == VK_ESCAPE) {
                CancelCapture();
                return 0;
            }
            if (vk == VK_RETURN) {
                FinishCapture(config_.screenshot_action == "save_to_file");
                return 0;
            }
            if (ctrl && vk == 'Z') {
                if (doc_.Undo()) InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
            if (ctrl && vk == 'C') {
                FinishCapture(false);
                return 0;
            }
            if (ctrl && vk == 'S') {
                FinishCapture(true);
                return 0;
            }
            if (vk == 'V') active_tool_ = AnnotationTool::Select;
            else if (vk == 'R') active_tool_ = AnnotationTool::Rect;
            else if (vk == 'O') active_tool_ = AnnotationTool::Ellipse;
            else if (vk == 'A') active_tool_ = AnnotationTool::Arrow;
            else if (vk == 'P') active_tool_ = AnnotationTool::Pen;
            else if (vk == 'M') active_tool_ = AnnotationTool::Mosaic;
            else if (vk == 'T') active_tool_ = AnnotationTool::Text;
            else if (vk == VK_DELETE) {
                doc_.ClearAnnotations();
            }
            InvalidateRect(overlay_hwnd_, nullptr, FALSE);
            return 0;
        }

        case WM_LBUTTONDBLCLK:
            if (!doc_.Selection().IsEmpty()) {
                const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
                if (doc_.Selection().Contains(p.x, p.y)) {
                    FinishCapture(config_.screenshot_action == "save_to_file");
                    return 0;
                }
            }
            return 0;

        case WM_LBUTTONDOWN: {
            const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
            if (text_edit_hwnd_) CommitTextEditor();

            // Check toolbar button clicks first
            std::vector<ToolbarButton> buttons;
            BuildToolbarLayout(buttons);
            for (const auto& btn : buttons) {
                if (btn.rect.Contains(p.x, p.y)) {
                    switch (btn.action_id) {
                        case ACT_TOOL_SELECT: active_tool_ = AnnotationTool::Select; break;
                        case ACT_TOOL_RECT: active_tool_ = AnnotationTool::Rect; break;
                        case ACT_TOOL_ELLIPSE: active_tool_ = AnnotationTool::Ellipse; break;
                        case ACT_TOOL_ARROW: active_tool_ = AnnotationTool::Arrow; break;
                        case ACT_TOOL_PEN: active_tool_ = AnnotationTool::Pen; break;
                        case ACT_TOOL_MOSAIC: active_tool_ = AnnotationTool::Mosaic; break;
                        case ACT_TOOL_TEXT: active_tool_ = AnnotationTool::Text; break;
                        case ACT_UNDO: doc_.Undo(); break;
                        case ACT_SAVE: FinishCapture(true); return 0;
                        case ACT_COPY: FinishCapture(false); return 0;
                        case ACT_CANCEL: CancelCapture(); return 0;
                        case ACT_CONFIRM: FinishCapture(config_.screenshot_action == "save_to_file"); return 0;
                    }
                    InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                    return 0;
                }
            }

            SetCapture(overlay_hwnd_);
            drag_start_ = p;
            drag_last_ = p;

            const ScreenRectF sel = doc_.Selection();
            if (sel.IsEmpty()) {
                drag_mode_ = DragMode::CreatingSelection;
                return 0;
            }

            const SelectionHandle handle = ScreenshotSelection::HitTestHandle(sel, p.x, p.y);
            if (handle != SelectionHandle::None && handle != SelectionHandle::Inside) {
                drag_mode_ = DragMode::ResizingSelection;
                resize_handle_ = handle;
                return 0;
            }

            if (sel.Contains(p.x, p.y)) {
                if (active_tool_ == AnnotationTool::Select) {
                    drag_mode_ = DragMode::MovingSelection;
                    return 0;
                }
                if (active_tool_ == AnnotationTool::Text) {
                    ReleaseCapture();
                    text_edit_pos_ = p;
                    text_edit_hwnd_ = CreateWindowExW(
                        WS_EX_CLIENTEDGE,
                        L"EDIT",
                        L"",
                        WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL,
                        static_cast<int>(p.x),
                        static_cast<int>(p.y),
                        180,
                        28,
                        overlay_hwnd_,
                        nullptr,
                        hinstance_,
                        nullptr
                    );
                    SetFocus(text_edit_hwnd_);
                    return 0;
                }
                drag_mode_ = DragMode::DrawingAnnotation;
                draft_annotation_ = AnnotationItem{};
                draft_annotation_.tool = active_tool_;
                draft_annotation_.color_rgba = active_color_rgba_;
                draft_annotation_.stroke_width = active_stroke_width_;
                draft_annotation_.start = p;
                draft_annotation_.end = p;
                draft_annotation_.bounds = ScreenRectF{p.x, p.y, 0.0f, 0.0f};
                draft_annotation_.points.push_back(p);
                return 0;
            }

            // Clicked outside current selection: start new selection
            doc_.ClearSelection();
            drag_mode_ = DragMode::CreatingSelection;
            InvalidateRect(overlay_hwnd_, nullptr, FALSE);
            return 0;
        }

        case WM_MOUSEMOVE: {
            const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
            if (drag_mode_ == DragMode::CreatingSelection) {
                const ScreenRectF r = ScreenshotSelection::Normalize(drag_start_, p);
                doc_.SetSelection(ScreenshotSelection::ClampToBounds(r, screen_bounds));
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
            if (drag_mode_ == DragMode::MovingSelection) {
                const float dx = p.x - drag_last_.x;
                const float dy = p.y - drag_last_.y;
                drag_last_ = p;
                doc_.SetSelection(ScreenshotSelection::MoveClamped(doc_.Selection(), dx, dy, screen_bounds));
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
            if (drag_mode_ == DragMode::ResizingSelection) {
                const float dx = p.x - drag_last_.x;
                const float dy = p.y - drag_last_.y;
                drag_last_ = p;
                doc_.SetSelection(ScreenshotSelection::ResizeByHandle(doc_.Selection(), resize_handle_, dx, dy, screen_bounds));
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
            if (drag_mode_ == DragMode::DrawingAnnotation) {
                draft_annotation_.end = p;
                draft_annotation_.bounds = ScreenshotSelection::Normalize(draft_annotation_.start, p);
                if (draft_annotation_.tool == AnnotationTool::Pen || draft_annotation_.tool == AnnotationTool::Mosaic) {
                    draft_annotation_.points.push_back(p);
                }
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }

            if (doc_.Selection().IsEmpty() && config_.screenshot_highlight_windows) {
                ScreenRectF match{};
                for (const auto& wr : window_rects_) {
                    if (wr.Contains(p.x, p.y)) {
                        match = wr;
                        break;
                    }
                }
                if (match.x != hovered_window_.x || match.y != hovered_window_.y ||
                    match.width != hovered_window_.width || match.height != hovered_window_.height) {
                    hovered_window_ = match;
                    InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                }
            }
            return 0;
        }

        case WM_LBUTTONUP: {
            const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
            if (GetCapture() == overlay_hwnd_) ReleaseCapture();

            if (drag_mode_ == DragMode::CreatingSelection) {
                const ScreenRectF r = ScreenshotSelection::Normalize(drag_start_, p);
                if (r.width < 6.0f && r.height < 6.0f && !hovered_window_.IsEmpty()) {
                    doc_.SetSelection(hovered_window_);
                } else if (r.width >= 6.0f && r.height >= 6.0f) {
                    doc_.SetSelection(ScreenshotSelection::ClampToBounds(r, screen_bounds));
                }
            } else if (drag_mode_ == DragMode::DrawingAnnotation) {
                doc_.AddAnnotation(draft_annotation_);
            }
            drag_mode_ = DragMode::None;
            InvalidateRect(overlay_hwnd_, nullptr, FALSE);
            return 0;
        }
    }

    return DefWindowProcW(overlay_hwnd_, msg, wParam, lParam);
}

} // namespace zhuo::win
