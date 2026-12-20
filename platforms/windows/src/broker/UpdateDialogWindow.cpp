#include "UpdateDialogWindow.h"

#include "CandidateWindow.h"
#include "ZhuoBrokerProtocol.h"

#include <dwmapi.h>

#include <algorithm>
#include <cmath>
#include <vector>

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

constexpr float kDialogShadowPad = 12.0f;
constexpr UINT_PTR kAnimTimerId = 401;

void DrawDWriteDialogText(
    ID2D1RenderTarget* rt,
    IDWriteFactory* dwrite,
    const std::string& utf8,
    const UpdateDialogRectF& rc,
    float font_size,
    bool bold,
    D2D1_COLOR_F color,
    DWRITE_TEXT_ALIGNMENT align = DWRITE_TEXT_ALIGNMENT_LEADING,
    DWRITE_PARAGRAPH_ALIGNMENT valign = DWRITE_PARAGRAPH_ALIGNMENT_CENTER,
    bool wrap = false
) {
    if (!rt || !dwrite || utf8.empty()) return;
    const std::wstring w = Utf8ToWide(utf8);
    if (w.empty()) return;

    IDWriteTextFormat* fmt = nullptr;
    if (SUCCEEDED(dwrite->CreateTextFormat(
            L"Microsoft YaHei UI",
            nullptr,
            bold ? DWRITE_FONT_WEIGHT_SEMI_BOLD : DWRITE_FONT_WEIGHT_NORMAL,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            font_size,
            L"zh-CN",
            &fmt)) &&
        fmt) {
        fmt->SetTextAlignment(align);
        fmt->SetParagraphAlignment(valign);
        fmt->SetWordWrapping(wrap ? DWRITE_WORD_WRAPPING_WRAP : DWRITE_WORD_WRAPPING_NO_WRAP);
        ID2D1SolidColorBrush* br = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(color, &br)) && br) {
            rt->DrawTextW(
                w.c_str(),
                static_cast<UINT32>(w.size()),
                fmt,
                D2D1::RectF(rc.x, rc.y, rc.x + rc.width, rc.y + rc.height),
                br,
                wrap ? D2D1_DRAW_TEXT_OPTIONS_CLIP : D2D1_DRAW_TEXT_OPTIONS_NONE
            );
            br->Release();
        }
        fmt->Release();
    }
}

float MeasureWrappedBulletHeight(
    IDWriteFactory* dwrite,
    const std::string& utf8,
    float max_width,
    float font_size
) {
    if (!dwrite || utf8.empty() || max_width <= 8.0f) return font_size * 1.5f;
    const std::wstring w = Utf8ToWide(utf8);
    float height = font_size * 1.5f;
    IDWriteTextFormat* fmt = nullptr;
    if (SUCCEEDED(dwrite->CreateTextFormat(
            L"Microsoft YaHei UI",
            nullptr,
            DWRITE_FONT_WEIGHT_NORMAL,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            font_size,
            L"zh-CN",
            &fmt)) &&
        fmt) {
        fmt->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
        IDWriteTextLayout* layout = nullptr;
        if (SUCCEEDED(dwrite->CreateTextLayout(
                w.c_str(),
                static_cast<UINT32>(w.size()),
                fmt,
                max_width,
                400.0f,
                &layout)) &&
            layout) {
            DWRITE_TEXT_METRICS m{};
            if (SUCCEEDED(layout->GetMetrics(&m))) {
                height = std::max(font_size * 1.45f, std::ceil(m.height));
            }
            layout->Release();
        }
        fmt->Release();
    }
    return height;
}

} // namespace

UpdateDialogWindow::~UpdateDialogWindow() {
    Destroy();
}

bool UpdateDialogWindow::Create(HINSTANCE hInstance, Callbacks callbacks) {
    callbacks_ = std::move(callbacks);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = &UpdateDialogWindow::WndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = L"ZhuoUpdateDialogWnd";
    RegisterClassExW(&wc);

    hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
        wc.lpszClassName,
        L"\u5353\u8F93\u5165\u6CD5 - \u5347\u7EA7\u63D0\u793A",
        WS_POPUP,
        0,
        0,
        464,
        392,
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

void UpdateDialogWindow::Destroy() {
    if (hwnd_ && anim_timer_active_) {
        KillTimer(hwnd_, kAnimTimerId);
        anim_timer_active_ = false;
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

bool UpdateDialogWindow::EnsureD2D() {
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

void UpdateDialogWindow::Show(const UpdateStateSnapshot& snap, bool activate_window) {
    if (!hwnd_) return;
    const bool version_changed = (snapshot_.target_version != snap.target_version);
    snapshot_ = snap;
    layout_ = ComputeUpdateDialogLayout(snapshot_);
    if (version_changed) {
        scroll_y_ = 0.0f;
    }
    const bool recenter = !visible_ && !has_custom_pos_;
    RenderAndPresent(recenter, activate_window);
    SyncAnimationTimer();
}

void UpdateDialogWindow::UpdateSnapshot(const UpdateStateSnapshot& snap) {
    if (!hwnd_) return;
    const bool version_changed = (snapshot_.target_version != snap.target_version);
    snapshot_ = snap;
    layout_ = ComputeUpdateDialogLayout(snapshot_);
    if (version_changed) {
        scroll_y_ = 0.0f;
    }
    if (!visible_) return;
    RenderAndPresent(false, false);
    SyncAnimationTimer();
}

void UpdateDialogWindow::Hide() {
    if (!hwnd_) return;
    if (anim_timer_active_) {
        KillTimer(hwnd_, kAnimTimerId);
        anim_timer_active_ = false;
    }
    dragging_ = false;
    hover_close_ = false;
    hover_primary_ = false;
    hover_secondary_ = false;
    ShowWindow(hwnd_, SW_HIDE);
    visible_ = false;
}

void UpdateDialogWindow::SyncAnimationTimer() {
    if (!hwnd_) return;
    const bool need_anim = visible_ && (
        snapshot_.stage == UpdateStage::Checking ||
        (snapshot_.stage == UpdateStage::Downloading && snapshot_.progress_pct < 0)
    );
    if (need_anim && !anim_timer_active_) {
        SetTimer(hwnd_, kAnimTimerId, 33, nullptr);
        anim_timer_active_ = true;
    } else if (!need_anim && anim_timer_active_) {
        KillTimer(hwnd_, kAnimTimerId);
        anim_timer_active_ = false;
    }
}

void UpdateDialogWindow::TriggerPrimaryAction() {
    if (snapshot_.stage == UpdateStage::Available ||
        snapshot_.stage == UpdateStage::ReadyToUpgrade ||
        (snapshot_.stage == UpdateStage::Error && !snapshot_.download_url.empty())) {
        if (callbacks_.on_start_upgrade) {
            callbacks_.on_start_upgrade();
        }
        return;
    }
    if (snapshot_.stage == UpdateStage::Idle || snapshot_.stage == UpdateStage::Error) {
        if (callbacks_.on_check_updates) {
            callbacks_.on_check_updates();
        }
        return;
    }
    if (snapshot_.stage == UpdateStage::UpToDate) {
        Hide();
        if (callbacks_.on_dismiss) callbacks_.on_dismiss();
    }
}

void UpdateDialogWindow::PaintIntoTarget(
    ID2D1RenderTarget* rt,
    IDWriteFactory* dwrite,
    const UpdateDialogLayout& layout,
    const UpdateStateSnapshot& snap,
    bool hover_close,
    bool hover_primary,
    bool hover_secondary,
    float scroll_y,
    float indeterminate_phase
) {
    if (!rt) return;

    ID2D1Factory* factory = nullptr;
    rt->GetFactory(&factory);

    const float w = layout.width;
    const float h = layout.height;
    const float r = layout.corner_radius;
    const D2D1_ROUNDED_RECT card_rr = D2D1::RoundedRect(D2D1::RectF(0.0f, 0.0f, w, h), r, r);

    // Clip entire card to rounded rectangle so header/body never bleed outside corners.
    ID2D1RoundedRectangleGeometry* card_geom = nullptr;
    ID2D1Layer* card_layer = nullptr;
    bool clipped_card = false;
    if (factory &&
        SUCCEEDED(factory->CreateRoundedRectangleGeometry(card_rr, &card_geom)) &&
        SUCCEEDED(rt->CreateLayer(&card_layer))) {
        rt->PushLayer(D2D1::LayerParameters(D2D1::RectF(0.0f, 0.0f, w, h), card_geom), card_layer);
        clipped_card = true;
    }

    // 1) Crisp light body surface
    ID2D1SolidColorBrush* body_bg = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(1.0f, 1.0f, 1.0f, 1.0f), &body_bg)) && body_bg) {
        rt->FillRectangle(D2D1::RectF(0.0f, 0.0f, w, h), body_bg);
        body_bg->Release();
    }

    // 2) Dark slate top header banner (inspired by classic desktop upgrade dialog)
    {
        ID2D1GradientStopCollection* stops = nullptr;
        D2D1_GRADIENT_STOP gs[2] = {
            {0.0f, D2D1::ColorF(0x363D49, 1.0f)},
            {1.0f, D2D1::ColorF(0x282D37, 1.0f)},
        };
        if (SUCCEEDED(rt->CreateGradientStopCollection(gs, 2, &stops)) && stops) {
            ID2D1LinearGradientBrush* hdr_br = nullptr;
            if (SUCCEEDED(rt->CreateLinearGradientBrush(
                    D2D1::LinearGradientBrushProperties(D2D1::Point2F(0.0f, 0.0f), D2D1::Point2F(0.0f, layout.header_height)),
                    stops,
                    &hdr_br)) &&
                hdr_br) {
                rt->FillRectangle(D2D1::RectF(0.0f, 0.0f, w, layout.header_height), hdr_br);
                hdr_br->Release();
            }
            stops->Release();
        } else {
            ID2D1SolidColorBrush* fallback = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(0x2E3440, 1.0f), &fallback)) && fallback) {
                rt->FillRectangle(D2D1::RectF(0.0f, 0.0f, w, layout.header_height), fallback);
                fallback->Release();
            }
        }
    }

    // Subtle header bottom divider
    ID2D1SolidColorBrush* hdr_div = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.16f), &hdr_div)) && hdr_div) {
        rt->DrawLine(
            D2D1::Point2F(0.0f, layout.header_height - 0.5f),
            D2D1::Point2F(w, layout.header_height - 0.5f),
            hdr_div,
            1.0f
        );
        hdr_div->Release();
    }

    // 3) Top-right 'x' close button
    if (hover_close) {
        ID2D1SolidColorBrush* cbg = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(1.0f, 1.0f, 1.0f, 0.14f), &cbg)) && cbg) {
            rt->FillRoundedRectangle(
                D2D1::RoundedRect(
                    D2D1::RectF(
                        layout.close_btn_rect.x + 2.0f,
                        layout.close_btn_rect.y + 2.0f,
                        layout.close_btn_rect.x + layout.close_btn_rect.width - 2.0f,
                        layout.close_btn_rect.y + layout.close_btn_rect.height - 2.0f
                    ),
                    6.0f,
                    6.0f
                ),
                cbg
            );
            cbg->Release();
        }
    }
    {
        const float cx = layout.close_btn_rect.x + layout.close_btn_rect.width * 0.5f;
        const float cy = layout.close_btn_rect.y + layout.close_btn_rect.height * 0.5f;
        const float arm = 5.5f;
        ID2D1SolidColorBrush* xbr = nullptr;
        const D2D1_COLOR_F xcol = hover_close
            ? D2D1::ColorF(1.0f, 1.0f, 1.0f, 0.96f)
            : D2D1::ColorF(0x9BA5B5, 0.92f);
        if (SUCCEEDED(rt->CreateSolidColorBrush(xcol, &xbr)) && xbr) {
            rt->DrawLine(D2D1::Point2F(cx - arm, cy - arm), D2D1::Point2F(cx + arm, cy + arm), xbr, 1.6f);
            rt->DrawLine(D2D1::Point2F(cx + arm, cy - arm), D2D1::Point2F(cx - arm, cy + arm), xbr, 1.6f);
            xbr->Release();
        }
    }

    // 4) Centered Brand Badge ("卓") + Brand Title ("卓输入法")
    {
        ID2D1GradientStopCollection* stops = nullptr;
        D2D1_GRADIENT_STOP gs[2] = {
            {0.0f, D2D1::ColorF(0x00B8FF, 1.0f)},
            {1.0f, D2D1::ColorF(0x1677FF, 1.0f)},
        };
        const D2D1_ROUNDED_RECT badge_rr = D2D1::RoundedRect(
            D2D1::RectF(
                layout.brand_badge_rect.x,
                layout.brand_badge_rect.y,
                layout.brand_badge_rect.x + layout.brand_badge_rect.width,
                layout.brand_badge_rect.y + layout.brand_badge_rect.height
            ),
            6.0f,
            6.0f
        );
        if (SUCCEEDED(rt->CreateGradientStopCollection(gs, 2, &stops)) && stops) {
            ID2D1LinearGradientBrush* bbr = nullptr;
            if (SUCCEEDED(rt->CreateLinearGradientBrush(
                    D2D1::LinearGradientBrushProperties(
                        D2D1::Point2F(layout.brand_badge_rect.x, layout.brand_badge_rect.y),
                        D2D1::Point2F(layout.brand_badge_rect.x + layout.brand_badge_rect.width, layout.brand_badge_rect.y + layout.brand_badge_rect.height)
                    ),
                    stops,
                    &bbr)) &&
                bbr) {
                rt->FillRoundedRectangle(badge_rr, bbr);
                bbr->Release();
            }
            stops->Release();
        }
        DrawDWriteDialogText(
            rt,
            dwrite,
            "\xE5\x8D\x93",
            layout.brand_badge_rect,
            13.0f,
            true,
            D2D1::ColorF(1.0f, 1.0f, 1.0f, 1.0f),
            DWRITE_TEXT_ALIGNMENT_CENTER,
            DWRITE_PARAGRAPH_ALIGNMENT_CENTER
        );
        DrawDWriteDialogText(
            rt,
            dwrite,
            "\xE5\x8D\x93\xE8\xBE\x93\xE5\x85\xA5\xE6\xB3\x95",
            layout.brand_title_rect,
            17.0f,
            true,
            D2D1::ColorF(1.0f, 1.0f, 1.0f, 0.96f),
            DWRITE_TEXT_ALIGNMENT_LEADING,
            DWRITE_PARAGRAPH_ALIGNMENT_CENTER
        );
    }

    // 5) Centered Headline + Version Subtitle
    DrawDWriteDialogText(
        rt,
        dwrite,
        layout.headline_text,
        layout.headline_rect,
        21.0f,
        true,
        D2D1::ColorF(1.0f, 1.0f, 1.0f, 0.98f),
        DWRITE_TEXT_ALIGNMENT_CENTER,
        DWRITE_PARAGRAPH_ALIGNMENT_CENTER
    );
    DrawDWriteDialogText(
        rt,
        dwrite,
        layout.subtitle_text,
        layout.subtitle_rect,
        12.5f,
        false,
        D2D1::ColorF(0x9BA6B8, 1.0f),
        DWRITE_TEXT_ALIGNMENT_CENTER,
        DWRITE_PARAGRAPH_ALIGNMENT_CENTER
    );

    // 6) Release Notes Heading + Scrollable Bulleted List
    DrawDWriteDialogText(
        rt,
        dwrite,
        "\xE6\x96\xB0\xE7\x89\x88\xE6\x9C\xAC\xE7\x89\xB9\xE6\x80\xA7\xEF\xBC\x9A",
        layout.notes_heading_rect,
        13.5f,
        true,
        D2D1::ColorF(0x1E2430, 1.0f),
        DWRITE_TEXT_ALIGNMENT_LEADING,
        DWRITE_PARAGRAPH_ALIGNMENT_CENTER
    );

    {
        const auto& vp = layout.notes_viewport_rect;
        rt->PushAxisAlignedClip(D2D1::RectF(vp.x, vp.y, vp.x + vp.width, vp.y + vp.height), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);

        const float font_sz = 12.6f;
        const float bullet_indent = 16.0f;
        const float text_w = vp.width - bullet_indent - 8.0f;
        float cur_y = vp.y - scroll_y;

        ID2D1SolidColorBrush* dot_br = nullptr;
        rt->CreateSolidColorBrush(D2D1::ColorF(0x525D70, 1.0f), &dot_br);

        for (const auto& line : layout.bullet_lines) {
            const float lh = MeasureWrappedBulletHeight(dwrite, line, text_w, font_sz);
            if (cur_y + lh >= vp.y - 4.0f && cur_y <= vp.y + vp.height + 4.0f) {
                if (dot_br) {
                    rt->FillEllipse(
                        D2D1::Ellipse(D2D1::Point2F(vp.x + 5.0f, cur_y + 9.0f), 2.2f, 2.2f),
                        dot_br
                    );
                }
                UpdateDialogRectF tr{vp.x + bullet_indent, cur_y, text_w, lh + 2.0f};
                DrawDWriteDialogText(
                    rt,
                    dwrite,
                    line,
                    tr,
                    font_sz,
                    false,
                    D2D1::ColorF(0x3A4252, 1.0f),
                    DWRITE_TEXT_ALIGNMENT_LEADING,
                    DWRITE_PARAGRAPH_ALIGNMENT_NEAR,
                    true
                );
            }
            cur_y += lh + 7.0f;
        }
        if (dot_br) dot_br->Release();

        const float total_notes_h = (cur_y + scroll_y) - vp.y;
        if (total_notes_h > vp.height + 2.0f) {
            const float sb_x = vp.x + vp.width - 4.0f;
            const float thumb_h = std::max(18.0f, vp.height * (vp.height / total_notes_h));
            const float max_s = std::max(1.0f, total_notes_h - vp.height);
            const float frac = std::clamp(scroll_y / max_s, 0.0f, 1.0f);
            const float thumb_y = vp.y + (vp.height - thumb_h) * frac;
            ID2D1SolidColorBrush* sbb = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(0x9BA6B8, 0.55f), &sbb)) && sbb) {
                rt->FillRoundedRectangle(
                    D2D1::RoundedRect(D2D1::RectF(sb_x, thumb_y, sb_x + 3.5f, thumb_y + thumb_h), 1.75f, 1.75f),
                    sbb
                );
                sbb->Release();
            }
        }
        rt->PopAxisAlignedClip();
    }

    // 7) Footer Progress Bar or Action Buttons
    if (layout.show_progress) {
        const auto& tr = layout.progress_track_rect;
        const float pr = tr.height * 0.5f;
        ID2D1SolidColorBrush* track_br = nullptr;
        if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(0xE8ECF2, 1.0f), &track_br)) && track_br) {
            rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(tr.x, tr.y, tr.x + tr.width, tr.y + tr.height), pr, pr), track_br);
            track_br->Release();
        }

        float fill_x0 = tr.x;
        float fill_x1 = tr.x;
        if (layout.progress_fraction >= 0.0f) {
            const float frac = std::clamp(layout.progress_fraction, 0.0f, 1.0f);
            if (frac > 0.0f) {
                fill_x1 = tr.x + std::max(tr.height, tr.width * frac);
            }
        } else {
            const float seg_w = tr.width * 0.34f;
            const float travel = tr.width + seg_w;
            const float pos = std::fmod(std::max(0.0f, indeterminate_phase), 1.0f) * travel - seg_w;
            fill_x0 = std::max(tr.x, tr.x + pos);
            fill_x1 = std::min(tr.x + tr.width, tr.x + pos + seg_w);
        }

        if (fill_x1 > fill_x0 + 0.5f) {
            ID2D1GradientStopCollection* stops = nullptr;
            D2D1_GRADIENT_STOP gs[2] = {
                {0.0f, D2D1::ColorF(0x00C2FF, 1.0f)},
                {1.0f, D2D1::ColorF(0x1677FF, 1.0f)},
            };
            const D2D1_ROUNDED_RECT fill_rr = D2D1::RoundedRect(D2D1::RectF(fill_x0, tr.y, fill_x1, tr.y + tr.height), pr, pr);
            if (SUCCEEDED(rt->CreateGradientStopCollection(gs, 2, &stops)) && stops) {
                ID2D1LinearGradientBrush* fbr = nullptr;
                if (SUCCEEDED(rt->CreateLinearGradientBrush(
                        D2D1::LinearGradientBrushProperties(D2D1::Point2F(tr.x, tr.y), D2D1::Point2F(tr.x + tr.width, tr.y)),
                        stops,
                        &fbr)) &&
                    fbr) {
                    rt->FillRoundedRectangle(fill_rr, fbr);
                    fbr->Release();
                }
                stops->Release();
            }
        }

        DrawDWriteDialogText(
            rt,
            dwrite,
            layout.progress_caption,
            layout.progress_caption_rect,
            12.2f,
            false,
            D2D1::ColorF(0x6E7787, 1.0f),
            DWRITE_TEXT_ALIGNMENT_CENTER,
            DWRITE_PARAGRAPH_ALIGNMENT_CENTER
        );
    } else {
        if (!layout.error_text.empty()) {
            DrawDWriteDialogText(
                rt,
                dwrite,
                layout.error_text,
                layout.error_rect,
                11.5f,
                false,
                D2D1::ColorF(0xD9383A, 1.0f),
                DWRITE_TEXT_ALIGNMENT_CENTER,
                DWRITE_PARAGRAPH_ALIGNMENT_CENTER
            );
        }
        if (layout.show_secondary_btn) {
            const auto& sr = layout.secondary_btn_rect;
            const D2D1_ROUNDED_RECT srr = D2D1::RoundedRect(D2D1::RectF(sr.x, sr.y, sr.x + sr.width, sr.y + sr.height), sr.height * 0.5f, sr.height * 0.5f);
            ID2D1SolidColorBrush* sbr = nullptr;
            if (SUCCEEDED(rt->CreateSolidColorBrush(
                    hover_secondary ? D2D1::ColorF(0xE6EBF3, 1.0f) : D2D1::ColorF(0xF2F4F8, 1.0f),
                    &sbr)) &&
                sbr) {
                rt->FillRoundedRectangle(srr, sbr);
                sbr->Release();
            }
            DrawDWriteDialogText(
                rt,
                dwrite,
                layout.secondary_btn_label,
                sr,
                12.5f,
                false,
                D2D1::ColorF(0x4E5869, 1.0f),
                DWRITE_TEXT_ALIGNMENT_CENTER,
                DWRITE_PARAGRAPH_ALIGNMENT_CENTER
            );
        }
        if (layout.show_primary_btn) {
            const auto& pr = layout.primary_btn_rect;
            const D2D1_ROUNDED_RECT prr = D2D1::RoundedRect(D2D1::RectF(pr.x, pr.y, pr.x + pr.width, pr.y + pr.height), pr.height * 0.5f, pr.height * 0.5f);
            ID2D1GradientStopCollection* stops = nullptr;
            D2D1_GRADIENT_STOP gs[2] = {
                {0.0f, hover_primary ? D2D1::ColorF(0x15CCFF, 1.0f) : D2D1::ColorF(0x00B8FF, 1.0f)},
                {1.0f, hover_primary ? D2D1::ColorF(0x2884FF, 1.0f) : D2D1::ColorF(0x1677FF, 1.0f)},
            };
            if (SUCCEEDED(rt->CreateGradientStopCollection(gs, 2, &stops)) && stops) {
                ID2D1LinearGradientBrush* pbr = nullptr;
                if (SUCCEEDED(rt->CreateLinearGradientBrush(
                        D2D1::LinearGradientBrushProperties(D2D1::Point2F(pr.x, pr.y), D2D1::Point2F(pr.x + pr.width, pr.y)),
                        stops,
                        &pbr)) &&
                    pbr) {
                    rt->FillRoundedRectangle(prr, pbr);
                    pbr->Release();
                }
                stops->Release();
            }
            DrawDWriteDialogText(
                rt,
                dwrite,
                layout.primary_btn_label,
                pr,
                12.8f,
                true,
                D2D1::ColorF(1.0f, 1.0f, 1.0f, 1.0f),
                DWRITE_TEXT_ALIGNMENT_CENTER,
                DWRITE_PARAGRAPH_ALIGNMENT_CENTER
            );
        }
    }

    if (clipped_card) {
        rt->PopLayer();
    }
    if (card_layer) card_layer->Release();
    if (card_geom) card_geom->Release();
    if (factory) factory->Release();

    // Subtle crisp outer border around the rounded card
    ID2D1SolidColorBrush* border_br = nullptr;
    if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(0x1F2430, 0.14f), &border_br)) && border_br) {
        rt->DrawRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(0.5f, 0.5f, w - 0.5f, h - 0.5f), r, r), border_br, 1.0f);
        border_br->Release();
    }
}

void UpdateDialogWindow::RenderAndPresent(bool recenter, bool activate_window) {
    if (!hwnd_ || !EnsureD2D()) return;

    // Clamp scroll offset against actual wrapped text height
    if (dwrite_factory_) {
        const float text_w = layout_.notes_viewport_rect.width - 24.0f;
        float total_h = 0.0f;
        for (const auto& line : layout_.bullet_lines) {
            total_h += MeasureWrappedBulletHeight(dwrite_factory_, line, text_w, 12.6f) + 7.0f;
        }
        max_scroll_y_ = std::max(0.0f, total_h - layout_.notes_viewport_rect.height);
        scroll_y_ = std::clamp(scroll_y_, 0.0f, max_scroll_y_);
    }

    POINT mon_pt{};
    if (has_custom_pos_) {
        mon_pt = POINT{wnd_x_ + 100, wnd_y_ + 100};
    } else {
        GetCursorPos(&mon_pt);
    }
    HMONITOR mon = MonitorFromPoint(mon_pt, MONITOR_DEFAULTTONEAREST);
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

    const int32_t card_px_w = std::max(1, static_cast<int32_t>(std::ceil(layout_.width * dpi_scale_)));
    const int32_t card_px_h = std::max(1, static_cast<int32_t>(std::ceil(layout_.height * dpi_scale_)));
    const int32_t pad_px = static_cast<int32_t>(std::lround(kDialogShadowPad * dpi_scale_));
    const int32_t total_px_w = card_px_w + pad_px * 2;
    const int32_t total_px_h = card_px_h + pad_px * 2;

    if (recenter || (!has_custom_pos_ && !visible_)) {
        const int32_t work_w = mi.rcWork.right - mi.rcWork.left;
        const int32_t work_h = mi.rcWork.bottom - mi.rcWork.top;
        wnd_x_ = mi.rcWork.left + (work_w - total_px_w) / 2;
        wnd_y_ = mi.rcWork.top + (work_h - total_px_h) / 2;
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
        dc_target_->Clear(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f));
        dc_target_->SetTransform(D2D1::Matrix3x2F::Translation(kDialogShadowPad, kDialogShadowPad));

        CandidateWindow::DrawSoftShadow(dc_target_, layout_.width, layout_.height, layout_.corner_radius);
        PaintIntoTarget(
            dc_target_,
            dwrite_factory_,
            layout_,
            snapshot_,
            hover_close_,
            hover_primary_,
            hover_secondary_,
            scroll_y_,
            indeterminate_phase_
        );

        dc_target_->SetTransform(D2D1::Matrix3x2F::Identity());
        dc_target_->EndDraw();

        POINT dst_pt{wnd_x_, wnd_y_};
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
            SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW | (activate_window ? 0 : SWP_NOACTIVATE)
        );
        visible_ = true;
    }
    if (activate_window) {
        SetForegroundWindow(hwnd_);
    }
}

LRESULT CALLBACK UpdateDialogWindow::WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<UpdateDialogWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) return self->HandleMessage(msg, wParam, lParam);
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT UpdateDialogWindow::HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_TIMER:
            if (wParam == kAnimTimerId && visible_) {
                indeterminate_phase_ = std::fmod(indeterminate_phase_ + 0.025f, 1.0f);
                RenderAndPresent(false, false);
                return 0;
            }
            break;

        case WM_SETCURSOR:
            if (LOWORD(lParam) == HTCLIENT) {
                const bool hand = hover_close_ || hover_primary_ || hover_secondary_;
                SetCursor(LoadCursorW(nullptr, hand ? IDC_HAND : IDC_ARROW));
                return TRUE;
            }
            break;

        case WM_MOUSEMOVE: {
            if (dragging_) {
                POINT pt{};
                GetCursorPos(&pt);
                wnd_x_ = drag_start_x_ + (pt.x - drag_start_cursor_.x);
                wnd_y_ = drag_start_y_ + (pt.y - drag_start_cursor_.y);
                has_custom_pos_ = true;
                SetWindowPos(hwnd_, nullptr, wnd_x_, wnd_y_, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
                return 0;
            }
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kDialogShadowPad;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kDialogShadowPad;
            const UpdateDialogHitType hit = HitTestUpdateDialog(layout_, dip_x, dip_y);
            const bool nc = (hit == UpdateDialogHitType::Close);
            const bool np = (hit == UpdateDialogHitType::PrimaryAction);
            const bool ns = (hit == UpdateDialogHitType::SecondaryAction);
            if (nc != hover_close_ || np != hover_primary_ || ns != hover_secondary_) {
                hover_close_ = nc;
                hover_primary_ = np;
                hover_secondary_ = ns;
                RenderAndPresent(false, false);
            }
            TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd_, 0};
            TrackMouseEvent(&tme);
            return 0;
        }

        case WM_MOUSELEAVE:
            if (hover_close_ || hover_primary_ || hover_secondary_) {
                hover_close_ = false;
                hover_primary_ = false;
                hover_secondary_ = false;
                RenderAndPresent(false, false);
            }
            return 0;

        case WM_LBUTTONDOWN: {
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kDialogShadowPad;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kDialogShadowPad;
            const UpdateDialogHitType hit = HitTestUpdateDialog(layout_, dip_x, dip_y);
            if (hit == UpdateDialogHitType::HeaderDrag) {
                dragging_ = true;
                GetCursorPos(&drag_start_cursor_);
                drag_start_x_ = wnd_x_;
                drag_start_y_ = wnd_y_;
                SetCapture(hwnd_);
            }
            return 0;
        }

        case WM_LBUTTONUP: {
            if (dragging_) {
                dragging_ = false;
                ReleaseCapture();
                return 0;
            }
            const float dip_x = static_cast<float>(static_cast<short>(LOWORD(lParam))) / dpi_scale_ - kDialogShadowPad;
            const float dip_y = static_cast<float>(static_cast<short>(HIWORD(lParam))) / dpi_scale_ - kDialogShadowPad;
            const UpdateDialogHitType hit = HitTestUpdateDialog(layout_, dip_x, dip_y);
            if (hit == UpdateDialogHitType::Close || hit == UpdateDialogHitType::SecondaryAction) {
                Hide();
                if (callbacks_.on_dismiss) callbacks_.on_dismiss();
            } else if (hit == UpdateDialogHitType::PrimaryAction) {
                TriggerPrimaryAction();
            }
            return 0;
        }

        case WM_MOUSEWHEEL: {
            if (max_scroll_y_ > 0.0f) {
                const short delta = GET_WHEEL_DELTA_WPARAM(wParam);
                const float step = (static_cast<float>(delta) / 120.0f) * -28.0f;
                const float next = std::clamp(scroll_y_ + step, 0.0f, max_scroll_y_);
                if (std::abs(next - scroll_y_) > 0.5f) {
                    scroll_y_ = next;
                    RenderAndPresent(false, false);
                }
            }
            return 0;
        }

        case WM_KEYDOWN:
            if (wParam == VK_ESCAPE) {
                Hide();
                if (callbacks_.on_dismiss) callbacks_.on_dismiss();
                return 0;
            }
            if (wParam == VK_RETURN) {
                TriggerPrimaryAction();
                return 0;
            }
            break;

        case WM_CLOSE:
            Hide();
            if (callbacks_.on_dismiss) callbacks_.on_dismiss();
            return 0;
    }
    return DefWindowProcW(hwnd_, msg, wParam, lParam);
}

} // namespace zhuo::win
