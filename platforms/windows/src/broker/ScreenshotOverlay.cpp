#include "ScreenshotOverlay.h"

#include "ZhuoBrokerProtocol.h"

#include <commdlg.h>
#include <dwmapi.h>
#include <objbase.h>
#include <shlobj.h>
#include <wincodec.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <unordered_set>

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

constexpr float kLineWidths[3] = {2.0f, 4.0f, 7.0f};

D2D1_COLOR_F RgbaToD2D(uint32_t rgba, float alpha_override = -1.0f) {
    const float r = ((rgba >> 24) & 0xFF) / 255.0f;
    const float g = ((rgba >> 16) & 0xFF) / 255.0f;
    const float b = ((rgba >> 8) & 0xFF) / 255.0f;
    const float a = alpha_override >= 0.0f ? alpha_override : ((rgba & 0xFF) / 255.0f);
    return D2D1::ColorF(r, g, b, a);
}

COLORREF RgbaToColorRef(uint32_t rgba) {
    return RGB((rgba >> 24) & 0xFF, (rgba >> 16) & 0xFF, (rgba >> 8) & 0xFF);
}

enum ToolbarActionId : int {
    ACT_NONE = 0,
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
    ACT_COLOR = 100,
    ACT_WIDTH = 200,
};

enum ContextMenuId : UINT {
    ID_SHOT_CTX_COPY = 5001,
    ID_SHOT_CTX_SAVE = 5002,
    ID_SHOT_CTX_CANCEL = 5003,
};

void DrawToolbarIcon(ID2D1RenderTarget* rt, IDWriteFactory* dwrite, int action_id, ScreenRectF br, D2D1_COLOR_F col) {
    if (!rt) return;
    ID2D1SolidColorBrush* fg = nullptr;
    if (FAILED(rt->CreateSolidColorBrush(col, &fg)) || !fg) return;

    ID2D1Factory* factory = nullptr;
    rt->GetFactory(&factory);
    ID2D1StrokeStyle* round_stroke = nullptr;
    if (factory) {
        D2D1_STROKE_STYLE_PROPERTIES sp = D2D1::StrokeStyleProperties(
            D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_LINE_JOIN_ROUND
        );
        factory->CreateStrokeStyle(&sp, nullptr, 0, &round_stroke);
    }

    const float cx = br.x + br.width * 0.5f;
    const float cy = br.y + br.height * 0.5f;

    switch (action_id) {
        case ACT_TOOL_SELECT: {
            if (factory) {
                ID2D1PathGeometry* geo = nullptr;
                if (SUCCEEDED(factory->CreatePathGeometry(&geo)) && geo) {
                    ID2D1GeometrySink* sink = nullptr;
                    if (SUCCEEDED(geo->Open(&sink)) && sink) {
                        sink->BeginFigure(D2D1::Point2F(cx - 4.5f, cy - 6.5f), D2D1_FIGURE_BEGIN_FILLED);
                        sink->AddLine(D2D1::Point2F(cx - 4.5f, cy + 5.5f));
                        sink->AddLine(D2D1::Point2F(cx - 1.2f, cy + 2.4f));
                        sink->AddLine(D2D1::Point2F(cx + 1.8f, cy + 6.8f));
                        sink->AddLine(D2D1::Point2F(cx + 3.4f, cy + 5.8f));
                        sink->AddLine(D2D1::Point2F(cx + 0.5f, cy + 1.6f));
                        sink->AddLine(D2D1::Point2F(cx + 4.8f, cy + 1.2f));
                        sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                        sink->Close();
                        sink->Release();
                        rt->FillGeometry(geo, fg);
                    }
                    geo->Release();
                }
            }
            break;
        }
        case ACT_TOOL_RECT:
            rt->DrawRectangle(D2D1::RectF(cx - 6.5f, cy - 4.8f, cx + 6.5f, cy + 4.8f), fg, 1.6f);
            break;
        case ACT_TOOL_ELLIPSE:
            rt->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), 6.2f, 5.2f), fg, 1.6f);
            break;
        case ACT_TOOL_ARROW: {
            const D2D1_POINT_2F p0 = D2D1::Point2F(cx - 6.0f, cy + 5.5f);
            const D2D1_POINT_2F p1 = D2D1::Point2F(cx + 5.5f, cy - 5.5f);
            rt->DrawLine(p0, p1, fg, 1.8f, round_stroke);
            rt->DrawLine(p1, D2D1::Point2F(cx - 0.5f, cy - 5.5f), fg, 1.8f, round_stroke);
            rt->DrawLine(p1, D2D1::Point2F(cx + 5.5f, cy + 0.5f), fg, 1.8f, round_stroke);
            break;
        }
        case ACT_TOOL_PEN: {
            rt->DrawLine(D2D1::Point2F(cx - 5.5f, cy + 5.5f), D2D1::Point2F(cx + 4.5f, cy - 4.5f), fg, 2.2f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx - 6.2f, cy + 6.2f), D2D1::Point2F(cx - 4.0f, cy + 4.0f), fg, 1.2f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx + 2.8f, cy - 2.8f), D2D1::Point2F(cx + 5.5f, cy - 5.5f), fg, 2.6f, round_stroke);
            break;
        }
        case ACT_TOOL_MOSAIC: {
            const float sz = 3.4f;
            const float gap = 1.1f;
            const float start_x = cx - (sz * 1.5f + gap);
            const float start_y = cy - (sz * 1.5f + gap);
            for (int r = 0; r < 3; ++r) {
                for (int c = 0; c < 3; ++c) {
                    if ((r + c) % 2 == 0) {
                        const float rx = start_x + c * (sz + gap);
                        const float ry = start_y + r * (sz + gap);
                        rt->FillRectangle(D2D1::RectF(rx, ry, rx + sz, ry + sz), fg);
                    } else {
                        const float rx = start_x + c * (sz + gap);
                        const float ry = start_y + r * (sz + gap);
                        rt->DrawRectangle(D2D1::RectF(rx, ry, rx + sz, ry + sz), fg, 0.9f);
                    }
                }
            }
            break;
        }
        case ACT_TOOL_TEXT:
            if (dwrite) {
                IDWriteTextFormat* fmt = nullptr;
                if (SUCCEEDED(dwrite->CreateTextFormat(L"Microsoft YaHei UI", nullptr, DWRITE_FONT_WEIGHT_BOLD, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 14.0f, L"zh-CN", &fmt)) && fmt) {
                    fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
                    fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                    rt->DrawTextW(L"T", 1, fmt, D2D1::RectF(br.x, br.y, br.Right(), br.Bottom()), fg);
                    fmt->Release();
                }
            }
            break;
        case ACT_UNDO: {
            rt->DrawLine(D2D1::Point2F(cx - 5.5f, cy - 1.5f), D2D1::Point2F(cx + 2.5f, cy - 1.5f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx + 2.5f, cy - 1.5f), D2D1::Point2F(cx + 5.0f, cy + 1.5f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx + 5.0f, cy + 1.5f), D2D1::Point2F(cx + 2.5f, cy + 4.5f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx + 2.5f, cy + 4.5f), D2D1::Point2F(cx - 2.0f, cy + 4.5f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx - 5.5f, cy - 1.5f), D2D1::Point2F(cx - 2.2f, cy - 4.8f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx - 5.5f, cy - 1.5f), D2D1::Point2F(cx - 2.2f, cy + 1.8f), fg, 1.7f, round_stroke);
            break;
        }
        case ACT_SAVE: {
            rt->DrawLine(D2D1::Point2F(cx, cy - 6.0f), D2D1::Point2F(cx, cy + 2.0f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx, cy + 2.0f), D2D1::Point2F(cx - 3.5f, cy - 1.5f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx, cy + 2.0f), D2D1::Point2F(cx + 3.5f, cy - 1.5f), fg, 1.7f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx - 6.0f, cy + 2.5f), D2D1::Point2F(cx - 6.0f, cy + 5.5f), fg, 1.6f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx - 6.0f, cy + 5.5f), D2D1::Point2F(cx + 6.0f, cy + 5.5f), fg, 1.6f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx + 6.0f, cy + 5.5f), D2D1::Point2F(cx + 6.0f, cy + 2.5f), fg, 1.6f, round_stroke);
            break;
        }
        case ACT_COPY: {
            rt->DrawRectangle(D2D1::RectF(cx - 5.5f, cy - 5.5f, cx + 1.5f, cy + 2.5f), fg, 1.4f);
            rt->DrawRectangle(D2D1::RectF(cx - 1.5f, cy - 2.0f, cx + 5.5f, cy + 6.0f), fg, 1.4f);
            break;
        }
        case ACT_CANCEL: {
            rt->DrawLine(D2D1::Point2F(cx - 4.5f, cy - 4.5f), D2D1::Point2F(cx + 4.5f, cy + 4.5f), fg, 1.9f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx + 4.5f, cy - 4.5f), D2D1::Point2F(cx - 4.5f, cy + 4.5f), fg, 1.9f, round_stroke);
            break;
        }
        case ACT_CONFIRM: {
            rt->DrawLine(D2D1::Point2F(cx - 5.2f, cy + 0.5f), D2D1::Point2F(cx - 1.2f, cy + 4.5f), fg, 2.2f, round_stroke);
            rt->DrawLine(D2D1::Point2F(cx - 1.2f, cy + 4.5f), D2D1::Point2F(cx + 5.8f, cy - 4.0f), fg, 2.2f, round_stroke);
            break;
        }
        default:
            break;
    }

    if (round_stroke) round_stroke->Release();
    if (factory) factory->Release();
    fg->Release();
}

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

    ID2D1Factory* factory = nullptr;
    rt->GetFactory(&factory);
    ID2D1StrokeStyle* round_stroke = nullptr;
    if (factory) {
        D2D1_STROKE_STYLE_PROPERTIES sp = D2D1::StrokeStyleProperties(
            D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_LINE_JOIN_ROUND
        );
        factory->CreateStrokeStyle(&sp, nullptr, 0, &round_stroke);
    }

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
            const float dx = p2.x - p1.x;
            const float dy = p2.y - p1.y;
            const float len = std::hypot(dx, dy);
            if (len > 4.0f) {
                const float angle = std::atan2(dy, dx);
                const float head_len = std::max(12.0f, ann.stroke_width * 4.0f);
                const float head_angle = 3.14159265f / 7.0f;
                const D2D1_POINT_2F left = D2D1::Point2F(
                    p2.x - head_len * std::cos(angle - head_angle),
                    p2.y - head_len * std::sin(angle - head_angle)
                );
                const D2D1_POINT_2F right = D2D1::Point2F(
                    p2.x - head_len * std::cos(angle + head_angle),
                    p2.y - head_len * std::sin(angle + head_angle)
                );
                const D2D1_POINT_2F shaft_end = D2D1::Point2F(
                    p2.x - (head_len * 0.65f) * std::cos(angle),
                    p2.y - (head_len * 0.65f) * std::sin(angle)
                );
                rt->DrawLine(p1, shaft_end, brush, ann.stroke_width, round_stroke);

                if (factory) {
                    ID2D1PathGeometry* geo = nullptr;
                    if (SUCCEEDED(factory->CreatePathGeometry(&geo)) && geo) {
                        ID2D1GeometrySink* sink = nullptr;
                        if (SUCCEEDED(geo->Open(&sink)) && sink) {
                            sink->BeginFigure(p2, D2D1_FIGURE_BEGIN_FILLED);
                            sink->AddLine(left);
                            sink->AddLine(right);
                            sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                            sink->Close();
                            sink->Release();
                            rt->FillGeometry(geo, brush);
                        }
                        geo->Release();
                    }
                }
            }
            break;
        }
        case AnnotationTool::Pen: {
            if (ann.points.size() >= 2 && factory) {
                ID2D1PathGeometry* geo = nullptr;
                if (SUCCEEDED(factory->CreatePathGeometry(&geo)) && geo) {
                    ID2D1GeometrySink* sink = nullptr;
                    if (SUCCEEDED(geo->Open(&sink)) && sink) {
                        sink->BeginFigure(pt(ann.points[0]), D2D1_FIGURE_BEGIN_HOLLOW);
                        for (size_t i = 1; i < ann.points.size(); ++i) {
                            sink->AddLine(pt(ann.points[i]));
                        }
                        sink->EndFigure(D2D1_FIGURE_END_OPEN);
                        sink->Close();
                        sink->Release();
                        rt->DrawGeometry(geo, brush, ann.stroke_width, round_stroke);
                    }
                    geo->Release();
                }
            }
            break;
        }
        case AnnotationTool::Mosaic: {
            if (ann.points.empty()) break;
            const int block = std::max(10, static_cast<int>(ann.stroke_width * 3.0f));
            const int brush_radius = std::max(block, static_cast<int>(std::lround(ann.stroke_width * 3.0f)));
            std::unordered_set<uint64_t> painted_cells;

            auto emit_blocks_at = [&](float px, float py) {
                const int cx = (static_cast<int>(px) / block) * block;
                const int cy = (static_cast<int>(py) / block) * block;
                for (int dy = -brush_radius; dy <= brush_radius; dy += block) {
                    for (int dx = -brush_radius; dx <= brush_radius; dx += block) {
                        if (dx * dx + dy * dy > brush_radius * brush_radius) continue;
                        const int bx = cx + dx;
                        const int by = cy + dy;
                        if (bx < 0 || by < 0 || bx >= src_w || by >= src_h) continue;
                        const uint64_t key = (static_cast<uint64_t>(static_cast<uint32_t>(bx)) << 32) | static_cast<uint32_t>(by);
                        if (!painted_cells.insert(key).second) continue;

                        const int sx = std::clamp(bx + block / 2, 0, std::max(0, src_w - 1));
                        const int sy = std::clamp(by + block / 2, 0, std::max(0, src_h - 1));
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
                                    static_cast<float>(bx) - offset_x,
                                    static_cast<float>(by) - offset_y,
                                    static_cast<float>(bx + block) - offset_x,
                                    static_cast<float>(by + block) - offset_y
                                ),
                                mb
                            );
                            mb->Release();
                        }
                    }
                }
            };

            emit_blocks_at(ann.points[0].x, ann.points[0].y);
            for (size_t i = 1; i < ann.points.size(); ++i) {
                const float x0 = ann.points[i - 1].x;
                const float y0 = ann.points[i - 1].y;
                const float x1 = ann.points[i].x;
                const float y1 = ann.points[i].y;
                const float dist = std::hypot(x1 - x0, y1 - y0);
                const int steps = std::max(1, static_cast<int>(std::ceil(dist / std::max(4.0f, block * 0.45f))));
                for (int s = 1; s <= steps; ++s) {
                    const float t = static_cast<float>(s) / static_cast<float>(steps);
                    emit_blocks_at(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t);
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

    if (round_stroke) round_stroke->Release();
    if (factory) factory->Release();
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
                    registration_warning_ = "\xE9\xBB\x98\xE8\xAE\xA4\xE5\xBF\xAB\xE6\x8D\xB7\xE9\x94\xAE\xE8\xA2\xAB\xE5\x8D\xA0\xE7\x94\xA8\xEF\xBC\x8C\xE5\xB7\xB2\xE8\x87\xAA\xE5\x8A\xA8\xE5\x88\x87\xE6\x8D\xA2\xE4\xB8\xBA " + FormatScreenshotHotkey(candidate);
                }
                return;
            }
        }
        registration_warning_ = "\xE6\x88\xAA\xE5\x9B\xBE\xE5\xBF\xAB\xE6\x8D\xB7\xE9\x94\xAE\xE6\xB3\xA8\xE5\x86\x8C\xE5\xA4\xB1\xE8\xB4\xA5\xEF\xBC\x8C\xE5\x8F\xAF\xE8\x83\xBD\xE8\xA2\xAB\xE5\x85\xB6\xE4\xBB\x96\xE5\xBA\x94\xE7\x94\xA8\xE5\x8D\xA0\xE7\x94\xA8";
    } else {
        if (RegisterHotKey(hotkey_host_hwnd_, static_cast<int>(hotkey_id_), configured.modifiers | MOD_NOREPEAT, configured.vk)) {
            hotkey_registered_ = true;
            effective_hotkey_ = configured;
        } else {
            registration_warning_ = "\xE5\xBF\xAB\xE6\x8D\xB7\xE9\x94\xAE " + FormatScreenshotHotkey(configured) + " \xE5\xB7\xB2\xE8\xA2\xAB\xE5\x8D\xA0\xE7\x94\xA8";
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
            const LONG_PTR ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
            if ((ex & WS_EX_TOOLWINDOW) != 0) return TRUE;
            wchar_t cls[64]{};
            GetClassNameW(hwnd, cls, 64);
            if (wcscmp(cls, L"Progman") == 0 || wcscmp(cls, L"WorkerW") == 0 ||
                wcscmp(cls, L"Shell_TrayWnd") == 0 || wcscmp(cls, L"Shell_SecondaryTrayWnd") == 0 ||
                wcscmp(cls, L"Windows.UI.Core.CoreWindow") == 0) {
                return TRUE;
            }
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
            if (w >= 40.0f && h >= 40.0f) {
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
        text_edit_orig_proc_ = nullptr;
    }
    if (text_edit_font_) {
        DeleteObject(text_edit_font_);
        text_edit_font_ = nullptr;
    }
    if (text_edit_brush_) {
        DeleteObject(text_edit_brush_);
        text_edit_brush_ = nullptr;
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
    hover_action_id_ = ACT_NONE;
    hover_param_ = 0;
    hover_tooltip_.clear();
}

void ScreenshotOverlay::BeginCapture(const WinAppConfig& cfg) {
    if (capturing_) return;
    if (!cfg.screenshot_enabled) {
        if (callbacks_.on_toast) {
            callbacks_.on_toast("\xE6\x88\xAA\xE5\x9B\xBE\xE5\x8A\x9F\xE8\x83\xBD\xE5\xB7\xB2\xE5\x9C\xA8\xE5\x81\x8F\xE5\xA5\xBD\xE8\xAE\xBE\xE7\xBD\xAE\xE4\xB8\xAD\xE5\x85\xB3\xE9\x97\xAD");
        }
        return;
    }

    config_ = cfg;
    active_color_hex_ = cfg.screenshot_ink_color;
    active_color_rgba_ = ParseHexRgbColor(cfg.screenshot_ink_color);
    const float target_w = static_cast<float>(cfg.screenshot_ink_width);
    active_stroke_width_ = kLineWidths[1];
    float best_diff = 999.0f;
    for (float lw : kLineWidths) {
        const float d = std::abs(lw - target_w);
        if (d < best_diff) {
            best_diff = d;
            active_stroke_width_ = lw;
        }
    }

    prev_fg_hwnd_ = GetForegroundWindow();
    if (callbacks_.on_before_capture) {
        callbacks_.on_before_capture();
    }
    Sleep(120);

    if (!EnsureD2D() || !CaptureVirtualDesktop()) {
        ReleaseCaptureBuffers();
        return;
    }
    if (cfg.screenshot_highlight_windows) {
        EnumerateVisibleWindows();
    }

    POINT pt{};
    GetCursorPos(&pt);
    mouse_pos_ = ScreenPointF{static_cast<float>(pt.x - vscreen_x_), static_cast<float>(pt.y - vscreen_y_)};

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

void ScreenshotOverlay::RestorePreviousFocus() {
    if (prev_fg_hwnd_ && IsWindow(prev_fg_hwnd_)) {
        SetForegroundWindow(prev_fg_hwnd_);
    }
    prev_fg_hwnd_ = nullptr;
}

void ScreenshotOverlay::CancelCapture() {
    capturing_ = false;
    ReleaseCaptureBuffers();
    RestorePreviousFocus();
}

ScreenshotOverlay::ToolbarLayout ScreenshotOverlay::BuildToolbarLayout() const {
    ToolbarLayout tl;
    const ScreenRectF sel = doc_.Selection();
    if (sel.IsEmpty()) return tl;

    const float tool_w = 28.0f;
    const float btn_h = 26.0f;
    const float swatch_w = 20.0f;
    const float width_w = 20.0f;
    const float confirm_w = 32.0f;
    const float gap = 3.0f;
    const float sep_pad = 6.0f;
    const float pad_x = 8.0f;
    const float pad_y = 6.0f;

    const auto& palette = ScreenshotInkPaletteHex();
    const float tools_w = 7.0f * tool_w + 6.0f * gap;
    const float colors_w = static_cast<float>(palette.size()) * swatch_w + static_cast<float>(palette.size() - 1) * gap;
    const float widths_w = 3.0f * width_w + 2.0f * gap;
    const float actions_w = 4.0f * tool_w + confirm_w + 4.0f * gap;
    const float total_w = pad_x * 2.0f + tools_w + colors_w + widths_w + actions_w + 3.0f * (1.0f + sep_pad * 2.0f);
    const float total_h = btn_h + pad_y * 2.0f;

    // Clamp to the monitor containing the selection center!
    POINT mon_pt{
        vscreen_x_ + static_cast<LONG>(sel.x + sel.width * 0.5f),
        vscreen_y_ + static_cast<LONG>(sel.y + sel.height * 0.5f)
    };
    HMONITOR mon = MonitorFromPoint(mon_pt, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(mon, &mi);
    const float m_left = static_cast<float>(mi.rcMonitor.left - vscreen_x_);
    const float m_top = static_cast<float>(mi.rcMonitor.top - vscreen_y_);
    const float m_right = static_cast<float>(mi.rcMonitor.right - vscreen_x_);
    const float m_bottom = static_cast<float>(mi.rcMonitor.bottom - vscreen_y_);

    const float margin = 10.0f;
    float bx = (sel.x + sel.width * 0.5f) - total_w * 0.5f;
    bx = std::clamp(bx, m_left + 6.0f, std::max(m_left + 6.0f, m_right - total_w - 6.0f));
    float by = sel.Bottom() + margin;
    if (by + total_h > m_bottom - 6.0f) {
        by = sel.y - margin - total_h;
    }
    if (by < m_top + 6.0f) {
        by = std::min(sel.Bottom() + margin, m_bottom - total_h - 6.0f);
    }
    by = std::clamp(by, m_top + 6.0f, std::max(m_top + 6.0f, m_bottom - total_h - 6.0f));

    tl.bar_rect = ScreenRectF{bx, by, total_w, total_h};
    float cx = bx + pad_x;
    const float cy = by + pad_y;

    const struct {
        int id;
        const char* tip;
        AnnotationTool tool;
    } tools[] = {
        {ACT_TOOL_SELECT, "\xE9\x80\x89\xE6\x8B\xA9 / \xE7\xA7\xBB\xE5\x8A\xA8 (V)", AnnotationTool::Select},
        {ACT_TOOL_RECT, "\xE7\x9F\xA9\xE5\xBD\xA2 (R)", AnnotationTool::Rect},
        {ACT_TOOL_ELLIPSE, "\xE6\xA4\xAD\xE5\x9C\x86 (O)", AnnotationTool::Ellipse},
        {ACT_TOOL_ARROW, "\xE7\xAE\xAD\xE5\xA4\xB4 (A)", AnnotationTool::Arrow},
        {ACT_TOOL_PEN, "\xE7\x94\xBB\xE7\xAC\x94 (P)", AnnotationTool::Pen},
        {ACT_TOOL_MOSAIC, "\xE9\xA9\xAC\xE8\xB5\x9B\xE5\x85\x8B (M)", AnnotationTool::Mosaic},
        {ACT_TOOL_TEXT, "\xE6\x96\x87\xE5\xAD\x97 (T)", AnnotationTool::Text},
    };
    for (size_t i = 0; i < sizeof(tools) / sizeof(tools[0]); ++i) {
        tl.buttons.push_back(ToolbarButton{
            ScreenRectF{cx, cy, tool_w, btn_h},
            tools[i].tip,
            tools[i].id,
            0,
            active_tool_ == tools[i].tool,
            true
        });
        cx += tool_w + (i + 1 < 7 ? gap : 0.0f);
    }

    cx += sep_pad;
    tl.separator_xs.push_back(cx);
    cx += 1.0f + sep_pad;

    for (size_t i = 0; i < palette.size(); ++i) {
        const uint32_t col_rgba = ParseHexRgbColor(palette[i]);
        tl.buttons.push_back(ToolbarButton{
            ScreenRectF{cx, cy + (btn_h - swatch_w) * 0.5f, swatch_w, swatch_w},
            "\xE6\xA0\x87\xE6\xB3\xA8\xE9\xA2\x9C\xE8\x89\xB2",
            ACT_COLOR,
            static_cast<int>(i),
            col_rgba == active_color_rgba_,
            true
        });
        cx += swatch_w + (i + 1 < palette.size() ? gap : 0.0f);
    }

    cx += sep_pad;
    tl.separator_xs.push_back(cx);
    cx += 1.0f + sep_pad;

    for (int i = 0; i < 3; ++i) {
        tl.buttons.push_back(ToolbarButton{
            ScreenRectF{cx, cy + (btn_h - width_w) * 0.5f, width_w, width_w},
            "\xE7\xBA\xBF\xE6\x9D\xA1\xE7\xB2\x97\xE7\xBB\x86",
            ACT_WIDTH,
            i,
            std::abs(active_stroke_width_ - kLineWidths[i]) < 0.5f,
            true
        });
        cx += width_w + (i + 1 < 3 ? gap : 0.0f);
    }

    cx += sep_pad;
    tl.separator_xs.push_back(cx);
    cx += 1.0f + sep_pad;

    const struct {
        int id;
        float w;
        const char* tip;
        bool enabled;
    } actions[] = {
        {ACT_UNDO, tool_w, "\xE6\x92\xA4\xE9\x94\x80 (Ctrl+Z)", doc_.CanUndo()},
        {ACT_SAVE, tool_w, "\xE4\xBF\x9D\xE5\xAD\x98\xE4\xB8\xBA PNG (Ctrl+S)", true},
        {ACT_COPY, tool_w, "\xE5\xA4\x8D\xE5\x88\xB6\xE5\x88\xB0\xE5\x89\xAA\xE8\xB4\xB4\xE6\x9D\xBF (Ctrl+C)", true},
        {ACT_CANCEL, tool_w, "\xE5\x8F\x96\xE6\xB6\x88 (Esc)", true},
        {ACT_CONFIRM, confirm_w, "\xE5\xAE\x8C\xE6\x88\x90 (Enter)", true},
    };
    for (size_t i = 0; i < sizeof(actions) / sizeof(actions[0]); ++i) {
        tl.buttons.push_back(ToolbarButton{
            ScreenRectF{cx, cy, actions[i].w, btn_h},
            actions[i].tip,
            actions[i].id,
            0,
            actions[i].id == ACT_CONFIRM,
            actions[i].enabled
        });
        cx += actions[i].w + (i + 1 < 5 ? gap : 0.0f);
    }

    return tl;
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

    // 46% dim mask matching macOS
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
        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.04f, 0.52f, 1.0f, 1.0f), &accent)) && accent) {
            rt_->DrawRectangle(sel_rc, accent, 1.5f);
            if (!doc_.Selection().IsEmpty()) {
                ID2D1SolidColorBrush* white = nullptr;
                rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &white);
                const float hx[3] = {active_rect.x, active_rect.x + active_rect.width * 0.5f, active_rect.Right()};
                const float hy[3] = {active_rect.y, active_rect.y + active_rect.height * 0.5f, active_rect.Bottom()};
                for (int iy = 0; iy < 3; ++iy) {
                    for (int ix = 0; ix < 3; ++ix) {
                        if (ix == 1 && iy == 1) continue;
                        const D2D1_ELLIPSE dot = D2D1::Ellipse(D2D1::Point2F(hx[ix], hy[iy]), 4.5f, 4.5f);
                        if (white) rt_->FillEllipse(dot, white);
                        rt_->DrawEllipse(dot, accent, 1.5f);
                    }
                }
                if (white) white->Release();
            }
            accent->Release();
        }

        // Dynamic size badge (`w × h`)
        if (dwrite_factory_) {
            const int rw = std::max(0, static_cast<int>(std::lround(active_rect.width)));
            const int rh = std::max(0, static_cast<int>(std::lround(active_rect.height)));
            const std::wstring size_w = std::to_wstring(rw) + L" \x00D7 " + std::to_wstring(rh);
            IDWriteTextFormat* fmt = nullptr;
            if (SUCCEEDED(dwrite_factory_->CreateTextFormat(L"Microsoft YaHei UI", nullptr, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 11.0f, L"zh-CN", &fmt)) && fmt) {
                fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
                fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                float badge_w = 80.0f;
                float badge_h = 21.0f;
                IDWriteTextLayout* tl = nullptr;
                if (SUCCEEDED(dwrite_factory_->CreateTextLayout(size_w.c_str(), static_cast<UINT32>(size_w.size()), fmt, 300.0f, 40.0f, &tl)) && tl) {
                    DWRITE_TEXT_METRICS tm{};
                    if (SUCCEEDED(tl->GetMetrics(&tm))) {
                        badge_w = std::ceil(tm.widthIncludingTrailingWhitespace) + 14.0f;
                        badge_h = std::ceil(tm.height) + 6.0f;
                    }
                    tl->Release();
                }
                float bx = active_rect.x;
                float by = active_rect.y >= badge_h + 6.0f ? (active_rect.y - badge_h - 6.0f) : (active_rect.y + 6.0f);
                bx = std::clamp(bx, 4.0f, std::max(4.0f, static_cast<float>(vscreen_w_) - badge_w - 4.0f));
                const D2D1_RECT_F badge_rc = D2D1::RectF(bx, by, bx + badge_w, by + badge_h);

                ID2D1SolidColorBrush* bbg = nullptr;
                ID2D1SolidColorBrush* bfg = nullptr;
                if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.72f), &bbg)) && bbg) {
                    rt_->FillRoundedRectangle(D2D1::RoundedRect(badge_rc, 4.0f, 4.0f), bbg);
                    bbg->Release();
                }
                if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &bfg)) && bfg) {
                    rt_->DrawTextW(size_w.c_str(), static_cast<UINT32>(size_w.size()), fmt, badge_rc, bfg);
                    bfg->Release();
                }
                fmt->Release();
            }
        }
    }

    // Crosshair guides before selection exists
    if (doc_.Selection().IsEmpty() && drag_mode_ != DragMode::CreatingSelection &&
        mouse_pos_.x >= 0.0f && mouse_pos_.y >= 0.0f) {
        ID2D1SolidColorBrush* sh = nullptr;
        ID2D1SolidColorBrush* ln = nullptr;
        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0, 0, 0, 0.35f), &sh)) && sh) {
            rt_->DrawLine(D2D1::Point2F(0.0f, mouse_pos_.y), D2D1::Point2F(static_cast<float>(vscreen_w_), mouse_pos_.y), sh, 2.0f);
            rt_->DrawLine(D2D1::Point2F(mouse_pos_.x, 0.0f), D2D1::Point2F(mouse_pos_.x, static_cast<float>(vscreen_h_)), sh, 2.0f);
            sh->Release();
        }
        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 0.85f), &ln)) && ln) {
            rt_->DrawLine(D2D1::Point2F(0.0f, mouse_pos_.y), D2D1::Point2F(static_cast<float>(vscreen_w_), mouse_pos_.y), ln, 0.75f);
            rt_->DrawLine(D2D1::Point2F(mouse_pos_.x, 0.0f), D2D1::Point2F(mouse_pos_.x, static_cast<float>(vscreen_h_)), ln, 0.75f);
            ln->Release();
        }
    }

    // Floating WeChat-style toolbar
    if (!doc_.Selection().IsEmpty() && drag_mode_ != DragMode::CreatingSelection) {
        const ToolbarLayout tl = BuildToolbarLayout();
        if (!tl.buttons.empty()) {
            const D2D1_ROUNDED_RECT bar_rr = D2D1::RoundedRect(
                D2D1::RectF(tl.bar_rect.x, tl.bar_rect.y, tl.bar_rect.Right(), tl.bar_rect.Bottom()),
                9.0f,
                9.0f
            );
            ID2D1SolidColorBrush* bar_bg = nullptr;
            ID2D1SolidColorBrush* bar_border = nullptr;
            if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.10f, 0.10f, 0.11f, 0.94f), &bar_bg)) && bar_bg) {
                rt_->FillRoundedRectangle(bar_rr, bar_bg);
                bar_bg->Release();
            }
            if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1.0f, 1.0f, 1.0f, 0.14f), &bar_border)) && bar_border) {
                rt_->DrawRoundedRectangle(bar_rr, bar_border, 1.0f);
                bar_border->Release();
            }

            ID2D1SolidColorBrush* sep_b = nullptr;
            if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1.0f, 1.0f, 1.0f, 0.16f), &sep_b)) && sep_b) {
                for (float sx : tl.separator_xs) {
                    rt_->DrawLine(D2D1::Point2F(sx, tl.bar_rect.y + 8.0f), D2D1::Point2F(sx, tl.bar_rect.Bottom() - 8.0f), sep_b, 1.0f);
                }
                sep_b->Release();
            }

            const auto& palette = ScreenshotInkPaletteHex();
            ScreenRectF hovered_btn_rect{};
            bool has_hover_rect = false;

            for (const auto& btn : tl.buttons) {
                const bool hovered = (btn.action_id == hover_action_id_ && btn.param == hover_param_ && btn.enabled);
                if (hovered) {
                    hovered_btn_rect = btn.rect;
                    has_hover_rect = true;
                }
                const D2D1_RECT_F br = D2D1::RectF(btn.rect.x, btn.rect.y, btn.rect.Right(), btn.rect.Bottom());

                if (btn.action_id == ACT_COLOR) {
                    if (btn.active || hovered) {
                        ID2D1SolidColorBrush* bgb = nullptr;
                        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, btn.active ? 0.18f : 0.10f), &bgb)) && bgb) {
                            rt_->FillRoundedRectangle(D2D1::RoundedRect(br, 4.0f, 4.0f), bgb);
                            bgb->Release();
                        }
                    }
                    const float cx = btn.rect.x + btn.rect.width * 0.5f;
                    const float cy = btn.rect.y + btn.rect.height * 0.5f;
                    const uint32_t col_rgba = (btn.param >= 0 && static_cast<size_t>(btn.param) < palette.size())
                        ? ParseHexRgbColor(palette[btn.param])
                        : 0xFF3B30FFu;
                    ID2D1SolidColorBrush* cb = nullptr;
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(RgbaToD2D(col_rgba), &cb)) && cb) {
                        rt_->FillEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), 6.0f, 6.0f), cb);
                        cb->Release();
                    }
                    if (btn.active) {
                        ID2D1SolidColorBrush* wr = nullptr;
                        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &wr)) && wr) {
                            rt_->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), 6.0f, 6.0f), wr, 1.8f);
                            wr->Release();
                        }
                    } else {
                        ID2D1SolidColorBrush* dr = nullptr;
                        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0, 0, 0, 0.24f), &dr)) && dr) {
                            rt_->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), 6.0f, 6.0f), dr, 0.75f);
                            dr->Release();
                        }
                    }
                    continue;
                }

                if (btn.action_id == ACT_WIDTH) {
                    if (btn.active || hovered) {
                        ID2D1SolidColorBrush* bgb = nullptr;
                        if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, btn.active ? 0.18f : 0.10f), &bgb)) && bgb) {
                            rt_->FillRoundedRectangle(D2D1::RoundedRect(br, 4.0f, 4.0f), bgb);
                            bgb->Release();
                        }
                    }
                    const float cx = btn.rect.x + btn.rect.width * 0.5f;
                    const float cy = btn.rect.y + btn.rect.height * 0.5f;
                    const float h = (btn.param >= 0 && btn.param < 3) ? kLineWidths[btn.param] : 4.0f;
                    ID2D1SolidColorBrush* wb = nullptr;
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 0.90f), &wb)) && wb) {
                        rt_->FillRoundedRectangle(
                            D2D1::RoundedRect(D2D1::RectF(cx - 7.0f, cy - h * 0.5f, cx + 7.0f, cy + h * 0.5f), h * 0.5f, h * 0.5f),
                            wb
                        );
                        wb->Release();
                    }
                    continue;
                }

                if (btn.action_id == ACT_CONFIRM || btn.active) {
                    ID2D1SolidColorBrush* ab = nullptr;
                    const D2D1_COLOR_F col = D2D1::ColorF(0.04f, 0.52f, 1.0f, hovered ? 1.0f : 0.92f);
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(col, &ab)) && ab) {
                        rt_->FillRoundedRectangle(D2D1::RoundedRect(br, 5.0f, 5.0f), ab);
                        ab->Release();
                    }
                } else if (hovered) {
                    ID2D1SolidColorBrush* hb = nullptr;
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 0.14f), &hb)) && hb) {
                        rt_->FillRoundedRectangle(D2D1::RoundedRect(br, 5.0f, 5.0f), hb);
                        hb->Release();
                    }
                }

                const float icon_alpha = !btn.enabled ? 0.30f : ((btn.active || btn.action_id == ACT_CONFIRM) ? 1.0f : 0.86f);
                DrawToolbarIcon(rt_, dwrite_factory_, btn.action_id, btn.rect, D2D1::ColorF(1, 1, 1, icon_alpha));
            }

            if (has_hover_rect && !hover_tooltip_.empty() && dwrite_factory_) {
                const std::wstring tw = Utf8ToWide(hover_tooltip_);
                IDWriteTextFormat* tfmt = nullptr;
                if (SUCCEEDED(dwrite_factory_->CreateTextFormat(L"Microsoft YaHei UI", nullptr, DWRITE_FONT_WEIGHT_MEDIUM, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 11.0f, L"zh-CN", &tfmt)) && tfmt) {
                    tfmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
                    tfmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                    float tw_dip = 72.0f;
                    IDWriteTextLayout* layout = nullptr;
                    if (SUCCEEDED(dwrite_factory_->CreateTextLayout(tw.c_str(), static_cast<UINT32>(tw.size()), tfmt, 300.0f, 30.0f, &layout)) && layout) {
                        DWRITE_TEXT_METRICS tm{};
                        if (SUCCEEDED(layout->GetMetrics(&tm))) {
                            tw_dip = std::ceil(tm.widthIncludingTrailingWhitespace) + 14.0f;
                        }
                        layout->Release();
                    }
                    const float th_dip = 22.0f;
                    float tx = hovered_btn_rect.x + hovered_btn_rect.width * 0.5f - tw_dip * 0.5f;
                    tx = std::clamp(tx, 6.0f, std::max(6.0f, static_cast<float>(vscreen_w_) - tw_dip - 6.0f));
                    float ty = tl.bar_rect.Bottom() + 6.0f;
                    if (ty + th_dip > static_cast<float>(vscreen_h_) - 6.0f) {
                        ty = tl.bar_rect.y - th_dip - 6.0f;
                    }
                    const D2D1_RECT_F tr = D2D1::RectF(tx, ty, tx + tw_dip, ty + th_dip);
                    ID2D1SolidColorBrush* tbg = nullptr;
                    ID2D1SolidColorBrush* tfg = nullptr;
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(0.08f, 0.08f, 0.10f, 0.90f), &tbg)) && tbg) {
                        rt_->FillRoundedRectangle(D2D1::RoundedRect(tr, 5.0f, 5.0f), tbg);
                        tbg->Release();
                    }
                    if (SUCCEEDED(rt_->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 0.95f), &tfg)) && tfg) {
                        rt_->DrawTextW(tw.c_str(), static_cast<UINT32>(tw.size()), tfmt, tr, tfg);
                        tfg->Release();
                    }
                    tfmt->Release();
                }
            }
        }
    }

    if (FAILED(rt_->EndDraw())) {
        screen_bitmap_->Release();
        screen_bitmap_ = nullptr;
        rt_->Release();
        rt_ = nullptr;
    }
}

LRESULT CALLBACK ScreenshotOverlay::TextEditSubclassProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto* self = reinterpret_cast<ScreenshotOverlay*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) {
        if (msg == WM_KEYDOWN) {
            if (wParam == VK_RETURN) {
                self->CommitTextEditor();
                InvalidateRect(self->overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
            if (wParam == VK_ESCAPE) {
                self->CancelTextEditor();
                InvalidateRect(self->overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
        } else if (msg == WM_CHAR && (wParam == '\r' || wParam == 0x1B)) {
            return 0;
        }
    }
    WNDPROC base = (self && self->text_edit_orig_proc_) ? self->text_edit_orig_proc_ : DefWindowProcW;
    return CallWindowProcW(base, hwnd, msg, wParam, lParam);
}

void ScreenshotOverlay::BeginTextEditing(ScreenPointF pos) {
    CommitTextEditor();
    text_edit_pos_ = pos;
    const int fpx = static_cast<int>(std::lround(14.0f + active_stroke_width_ * 1.5f));
    text_edit_font_ = CreateFontW(
        -fpx, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_SWISS, L"Microsoft YaHei UI"
    );
    text_edit_brush_ = CreateSolidBrush(RGB(28, 30, 36));
    text_edit_hwnd_ = CreateWindowExW(
        0,
        L"EDIT",
        L"",
        WS_CHILD | WS_VISIBLE | WS_BORDER | ES_AUTOHSCROLL,
        static_cast<int>(pos.x),
        static_cast<int>(pos.y),
        220,
        fpx + 10,
        overlay_hwnd_,
        nullptr,
        hinstance_,
        nullptr
    );
    if (text_edit_hwnd_) {
        if (text_edit_font_) {
            SendMessageW(text_edit_hwnd_, WM_SETFONT, reinterpret_cast<WPARAM>(text_edit_font_), TRUE);
        }
        SetWindowLongPtrW(text_edit_hwnd_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
        text_edit_orig_proc_ = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
            text_edit_hwnd_,
            GWLP_WNDPROC,
            reinterpret_cast<LONG_PTR>(&ScreenshotOverlay::TextEditSubclassProc)
        ));
        SetFocus(text_edit_hwnd_);
    }
}

void ScreenshotOverlay::CommitTextEditor() {
    if (!text_edit_hwnd_) return;
    const int len = GetWindowTextLengthW(text_edit_hwnd_);
    if (len > 0) {
        std::wstring w(static_cast<size_t>(len) + 1, L'\0');
        GetWindowTextW(text_edit_hwnd_, w.data(), len + 1);
        w.resize(static_cast<size_t>(len));
        const std::string utf8 = WideToUtf8(w);
        if (!utf8.empty()) {
            AnnotationItem item;
            item.tool = AnnotationTool::Text;
            item.color_rgba = active_color_rgba_;
            item.stroke_width = active_stroke_width_;
            item.start = text_edit_pos_;
            item.text = utf8;
            doc_.AddAnnotation(std::move(item));
        }
    }
    DestroyWindow(text_edit_hwnd_);
    text_edit_hwnd_ = nullptr;
    text_edit_orig_proc_ = nullptr;
    if (text_edit_font_) {
        DeleteObject(text_edit_font_);
        text_edit_font_ = nullptr;
    }
    if (text_edit_brush_) {
        DeleteObject(text_edit_brush_);
        text_edit_brush_ = nullptr;
    }
    if (overlay_hwnd_) SetFocus(overlay_hwnd_);
}

void ScreenshotOverlay::CancelTextEditor() {
    if (!text_edit_hwnd_) return;
    DestroyWindow(text_edit_hwnd_);
    text_edit_hwnd_ = nullptr;
    text_edit_orig_proc_ = nullptr;
    if (text_edit_font_) {
        DeleteObject(text_edit_font_);
        text_edit_font_ = nullptr;
    }
    if (text_edit_brush_) {
        DeleteObject(text_edit_brush_);
        text_edit_brush_ = nullptr;
    }
    if (overlay_hwnd_) SetFocus(overlay_hwnd_);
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

    const size_t px_bytes = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
    HGLOBAL hdib = GlobalAlloc(GMEM_MOVEABLE, sizeof(BITMAPV5HEADER) + px_bytes);
    if (hdib) {
        auto* hdr = static_cast<BITMAPV5HEADER*>(GlobalLock(hdib));
        if (hdr) {
            std::memset(hdr, 0, sizeof(BITMAPV5HEADER));
            hdr->bV5Size = sizeof(BITMAPV5HEADER);
            hdr->bV5Width = static_cast<LONG>(w);
            hdr->bV5Height = -static_cast<LONG>(h);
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

bool ScreenshotOverlay::SavePngDialog(const std::vector<uint8_t>& png, std::string* out_filename) {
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

    std::wstring init_dir;
    wchar_t* desktop = nullptr;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Desktop, 0, nullptr, &desktop)) && desktop) {
        init_dir = desktop;
        CoTaskMemFree(desktop);
    }

    OPENFILENAMEW ofn{};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = overlay_hwnd_;
    ofn.lpstrFilter = L"PNG \u56FE\u7247 (*.png)\0*.png\0";
    ofn.lpstrFile = name_buf;
    ofn.nMaxFile = static_cast<DWORD>(sizeof(name_buf) / sizeof(name_buf[0]));
    ofn.lpstrInitialDir = init_dir.empty() ? nullptr : init_dir.c_str();
    ofn.lpstrDefExt = L"png";
    ofn.Flags = OFN_OVERWRITEPROMPT;
    if (!GetSaveFileNameW(&ofn)) return false;

    const std::string full_utf8 = WideToUtf8(name_buf);
    std::ofstream out(full_utf8, std::ios::binary | std::ios::trunc);
    if (!out) return false;
    out.write(reinterpret_cast<const char*>(png.data()), static_cast<std::streamsize>(png.size()));
    if (out_filename) {
        const size_t slash = full_utf8.find_last_of("\\/");
        *out_filename = (slash == std::string::npos) ? full_utf8 : full_utf8.substr(slash + 1);
    }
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
            std::string saved_name;
            if (SavePngDialog(png, &saved_name)) {
                toast = "\xE5\xB7\xB2\xE4\xBF\x9D\xE5\xAD\x98 " + saved_name;
            }
        } else {
            if (CopyBitmapAndPngToClipboard(bgra.data(), w, h, png)) {
                if (config_.screenshot_play_sound) {
                    MessageBeep(MB_OK);
                }
                toast = "\xE6\x88\xAA\xE5\x9B\xBE\xE5\xB7\xB2\xE5\xA4\x8D\xE5\x88\xB6\xE5\x88\xB0\xE5\x89\xAA\xE8\xB4\xB4\xE6\x9D\xBF";
            }
        }
    }

    CancelCapture();
    if (!toast.empty() && callbacks_.on_toast) {
        callbacks_.on_toast(toast);
    }
}

void ScreenshotOverlay::ShowContextMenu(ScreenPointF pt) {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;
    const ScreenRectF sel = doc_.Selection();
    if (!sel.IsEmpty() && sel.Contains(pt.x, pt.y)) {
        AppendMenuW(menu, MF_STRING, ID_SHOT_CTX_COPY, L"\u590D\u5236\u5230\u526A\u8D34\u677F");
        AppendMenuW(menu, MF_STRING, ID_SHOT_CTX_SAVE, L"\u4FDD\u5B58\u4E3A PNG...");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    }
    AppendMenuW(menu, MF_STRING, ID_SHOT_CTX_CANCEL, L"\u53D6\u6D88\u622A\u56FE");

    POINT spt{vscreen_x_ + static_cast<LONG>(pt.x), vscreen_y_ + static_cast<LONG>(pt.y)};
    const UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, spt.x, spt.y, 0, overlay_hwnd_, nullptr);
    DestroyMenu(menu);

    if (cmd == ID_SHOT_CTX_COPY) {
        FinishCapture(false);
    } else if (cmd == ID_SHOT_CTX_SAVE) {
        FinishCapture(true);
    } else if (cmd == ID_SHOT_CTX_CANCEL) {
        CancelCapture();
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

        case WM_CTLCOLOREDIT: {
            if (reinterpret_cast<HWND>(lParam) == text_edit_hwnd_) {
                HDC hdc = reinterpret_cast<HDC>(wParam);
                SetTextColor(hdc, RgbaToColorRef(active_color_rgba_));
                SetBkColor(hdc, RGB(28, 30, 36));
                return reinterpret_cast<LRESULT>(text_edit_brush_ ? text_edit_brush_ : GetStockObject(BLACK_BRUSH));
            }
            break;
        }

        case WM_SETCURSOR: {
            if (LOWORD(lParam) == HTCLIENT) {
                const ScreenRectF sel = doc_.Selection();
                if (!sel.IsEmpty()) {
                    const ToolbarLayout tl = BuildToolbarLayout();
                    if (tl.bar_rect.Contains(mouse_pos_.x, mouse_pos_.y)) {
                        SetCursor(LoadCursorW(nullptr, IDC_ARROW));
                        return TRUE;
                    }
                    const SelectionHandle h = ScreenshotSelection::HitTestHandle(sel, mouse_pos_.x, mouse_pos_.y);
                    switch (h) {
                        case SelectionHandle::TopLeft:
                        case SelectionHandle::BottomRight:
                            SetCursor(LoadCursorW(nullptr, IDC_SIZENWSE));
                            return TRUE;
                        case SelectionHandle::TopRight:
                        case SelectionHandle::BottomLeft:
                            SetCursor(LoadCursorW(nullptr, IDC_SIZENESW));
                            return TRUE;
                        case SelectionHandle::Left:
                        case SelectionHandle::Right:
                            SetCursor(LoadCursorW(nullptr, IDC_SIZEWE));
                            return TRUE;
                        case SelectionHandle::Top:
                        case SelectionHandle::Bottom:
                            SetCursor(LoadCursorW(nullptr, IDC_SIZENS));
                            return TRUE;
                        case SelectionHandle::Inside:
                            if (active_tool_ == AnnotationTool::Select) {
                                SetCursor(LoadCursorW(nullptr, IDC_SIZEALL));
                            } else if (active_tool_ == AnnotationTool::Text) {
                                SetCursor(LoadCursorW(nullptr, IDC_IBEAM));
                            } else {
                                SetCursor(LoadCursorW(nullptr, IDC_CROSS));
                            }
                            return TRUE;
                        default:
                            break;
                    }
                }
                SetCursor(LoadCursorW(nullptr, IDC_CROSS));
                return TRUE;
            }
            break;
        }

        case WM_RBUTTONUP: {
            const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
            if (!doc_.Selection().IsEmpty()) {
                ShowContextMenu(p);
            } else {
                CancelCapture();
            }
            return 0;
        }

        case WM_KEYDOWN: {
            const uint32_t vk = static_cast<uint32_t>(wParam);
            const bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
            const bool shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
            if (vk == VK_ESCAPE) {
                if (text_edit_hwnd_) {
                    CancelTextEditor();
                    InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                } else {
                    CancelCapture();
                }
                return 0;
            }
            if (vk == VK_RETURN) {
                if (!doc_.Selection().IsEmpty()) {
                    FinishCapture(config_.screenshot_action == "save_to_file");
                }
                return 0;
            }
            if (ctrl && vk == 'Z') {
                if (doc_.Undo()) InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
            if (ctrl && vk == 'C') {
                if (!doc_.Selection().IsEmpty()) FinishCapture(false);
                return 0;
            }
            if (ctrl && vk == 'S') {
                if (!doc_.Selection().IsEmpty()) FinishCapture(true);
                return 0;
            }
            if (!doc_.Selection().IsEmpty() && (vk == VK_LEFT || vk == VK_RIGHT || vk == VK_UP || vk == VK_DOWN)) {
                const float step = shift ? 10.0f : 1.0f;
                float dx = 0.0f, dy = 0.0f;
                if (vk == VK_LEFT) dx = -step;
                else if (vk == VK_RIGHT) dx = step;
                else if (vk == VK_UP) dy = -step;
                else if (vk == VK_DOWN) dy = step;
                doc_.SetSelection(ScreenshotSelection::MoveClamped(doc_.Selection(), dx, dy, screen_bounds));
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }
            if (vk == 'V') active_tool_ = AnnotationTool::Select;
            else if (vk == 'R') active_tool_ = AnnotationTool::Rect;
            else if (vk == 'O') active_tool_ = AnnotationTool::Ellipse;
            else if (vk == 'A') active_tool_ = AnnotationTool::Arrow;
            else if (vk == 'P') active_tool_ = AnnotationTool::Pen;
            else if (vk == 'M') active_tool_ = AnnotationTool::Mosaic;
            else if (vk == 'T') active_tool_ = AnnotationTool::Text;
            else if (vk == VK_DELETE || vk == VK_BACK) {
                doc_.ClearAnnotations();
            }
            InvalidateRect(overlay_hwnd_, nullptr, FALSE);
            return 0;
        }

        case WM_LBUTTONDBLCLK:
            if (!doc_.Selection().IsEmpty() && active_tool_ != AnnotationTool::Text) {
                const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
                if (doc_.Selection().Contains(p.x, p.y)) {
                    FinishCapture(config_.screenshot_action == "save_to_file");
                    return 0;
                }
            }
            return 0;

        case WM_LBUTTONDOWN: {
            const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
            mouse_pos_ = p;
            has_dragged_ = false;
            if (text_edit_hwnd_) {
                CommitTextEditor();
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }

            const ToolbarLayout tl = BuildToolbarLayout();
            for (const auto& btn : tl.buttons) {
                if (btn.rect.Contains(p.x, p.y)) {
                    if (!btn.enabled) return 0;
                    switch (btn.action_id) {
                        case ACT_TOOL_SELECT: active_tool_ = AnnotationTool::Select; break;
                        case ACT_TOOL_RECT: active_tool_ = AnnotationTool::Rect; break;
                        case ACT_TOOL_ELLIPSE: active_tool_ = AnnotationTool::Ellipse; break;
                        case ACT_TOOL_ARROW: active_tool_ = AnnotationTool::Arrow; break;
                        case ACT_TOOL_PEN: active_tool_ = AnnotationTool::Pen; break;
                        case ACT_TOOL_MOSAIC: active_tool_ = AnnotationTool::Mosaic; break;
                        case ACT_TOOL_TEXT: active_tool_ = AnnotationTool::Text; break;
                        case ACT_COLOR: {
                            const auto& palette = ScreenshotInkPaletteHex();
                            if (btn.param >= 0 && static_cast<size_t>(btn.param) < palette.size()) {
                                active_color_hex_ = palette[btn.param];
                                active_color_rgba_ = ParseHexRgbColor(active_color_hex_);
                                if (callbacks_.on_ink_changed) {
                                    callbacks_.on_ink_changed(active_color_hex_, active_stroke_width_);
                                }
                            }
                            break;
                        }
                        case ACT_WIDTH: {
                            if (btn.param >= 0 && btn.param < 3) {
                                active_stroke_width_ = kLineWidths[btn.param];
                                if (callbacks_.on_ink_changed) {
                                    callbacks_.on_ink_changed(active_color_hex_, active_stroke_width_);
                                }
                            }
                            break;
                        }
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
                    BeginTextEditing(p);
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

            doc_.ClearSelection();
            drag_mode_ = DragMode::CreatingSelection;
            InvalidateRect(overlay_hwnd_, nullptr, FALSE);
            return 0;
        }

        case WM_MOUSEMOVE: {
            const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
            mouse_pos_ = p;
            if (std::hypot(p.x - drag_start_.x, p.y - drag_start_.y) > 2.0f) {
                has_dragged_ = true;
            }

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
                const ScreenRectF sel = doc_.Selection();
                const ScreenPointF clamped{
                    std::clamp(p.x, sel.x, sel.Right()),
                    std::clamp(p.y, sel.y, sel.Bottom())
                };
                draft_annotation_.end = clamped;
                draft_annotation_.bounds = ScreenshotSelection::Normalize(draft_annotation_.start, clamped);
                if (draft_annotation_.tool == AnnotationTool::Pen || draft_annotation_.tool == AnnotationTool::Mosaic) {
                    const auto& last = draft_annotation_.points.back();
                    if (std::hypot(clamped.x - last.x, clamped.y - last.y) >= 1.5f) {
                        draft_annotation_.points.push_back(clamped);
                    }
                }
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }

            if (doc_.Selection().IsEmpty()) {
                if (config_.screenshot_highlight_windows) {
                    ScreenRectF match{};
                    for (const auto& wr : window_rects_) {
                        if (wr.Contains(p.x, p.y)) {
                            match = wr;
                            break;
                        }
                    }
                    hovered_window_ = match;
                }
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
                return 0;
            }

            // Update toolbar hover state
            int next_act = ACT_NONE;
            int next_param = 0;
            std::string next_tip;
            const ToolbarLayout tl = BuildToolbarLayout();
            for (const auto& btn : tl.buttons) {
                if (btn.rect.Contains(p.x, p.y)) {
                    next_act = btn.action_id;
                    next_param = btn.param;
                    next_tip = btn.tooltip;
                    break;
                }
            }
            if (next_act != hover_action_id_ || next_param != hover_param_) {
                hover_action_id_ = next_act;
                hover_param_ = next_param;
                hover_tooltip_ = std::move(next_tip);
                InvalidateRect(overlay_hwnd_, nullptr, FALSE);
            }
            return 0;
        }

        case WM_LBUTTONUP: {
            const ScreenPointF p{static_cast<float>(static_cast<short>(LOWORD(lParam))), static_cast<float>(static_cast<short>(HIWORD(lParam)))};
            mouse_pos_ = p;
            if (GetCapture() == overlay_hwnd_) ReleaseCapture();

            if (drag_mode_ == DragMode::CreatingSelection) {
                const ScreenRectF r = ScreenshotSelection::Normalize(drag_start_, p);
                if (has_dragged_ && r.width >= 8.0f && r.height >= 8.0f) {
                    doc_.SetSelection(ScreenshotSelection::ClampToBounds(r, screen_bounds));
                } else if (!has_dragged_ && !hovered_window_.IsEmpty()) {
                    doc_.SetSelection(hovered_window_);
                } else {
                    doc_.ClearSelection();
                }
            } else if (drag_mode_ == DragMode::DrawingAnnotation) {
                bool renderable = false;
                switch (draft_annotation_.tool) {
                    case AnnotationTool::Rect:
                    case AnnotationTool::Ellipse:
                    case AnnotationTool::Arrow:
                        renderable = std::abs(draft_annotation_.start.x - draft_annotation_.end.x) > 1.0f ||
                                     std::abs(draft_annotation_.start.y - draft_annotation_.end.y) > 1.0f;
                        break;
                    case AnnotationTool::Pen:
                    case AnnotationTool::Mosaic:
                        renderable = draft_annotation_.points.size() >= 2;
                        break;
                    default:
                        break;
                }
                if (renderable) {
                    doc_.AddAnnotation(draft_annotation_);
                }
            }
            drag_mode_ = DragMode::None;
            InvalidateRect(overlay_hwnd_, nullptr, FALSE);
            return 0;
        }
    }

    return DefWindowProcW(overlay_hwnd_, msg, wParam, lParam);
}

} // namespace zhuo::win
