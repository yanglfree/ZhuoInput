#pragma once

#include "ZhuoBrokerProtocol.h"
#include "ZhuoCandidateLayout.h"
#include "ZhuoWinConfig.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>

#include <cstdint>
#include <functional>

namespace zhuo::win {

bool IsWindowsSystemDarkMode();

/// Per-Monitor DPI-Aware V2 layered Direct2D + DirectWrite candidate popup window.
class CandidateWindow {
public:
    using SelectCallback = std::function<void(uint32_t index_in_page)>;
    using StepPageCallback = std::function<void(bool forward)>;

    CandidateWindow() = default;
    ~CandidateWindow();

    CandidateWindow(const CandidateWindow&) = delete;
    CandidateWindow& operator=(const CandidateWindow&) = delete;

    bool Create(HINSTANCE hInstance, SelectCallback on_select, StepPageCallback on_step);
    void Destroy();

    void ShowOrUpdate(const KeyResultPayload& res, const CaretRectDto& caret_rect, const WinAppConfig& cfg);
    void Hide();
    bool IsVisible() const { return visible_; }

    static void PaintIntoTarget(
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
    );

    static CandidateLayoutResult ComputeDWriteLayout(
        IDWriteFactory* dwrite,
        const KeyResultPayload& res,
        CandidateOrientationPref orientation,
        float font_size
    );

private:
    bool EnsureD2D();
    void RenderAndPresent(const WinAppConfig& cfg, const CaretRectDto& caret_rect);
    static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    LRESULT HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam);

    HWND hwnd_ = nullptr;
    ID2D1Factory* d2d_factory_ = nullptr;
    IDWriteFactory* dwrite_factory_ = nullptr;
    ID2D1DCRenderTarget* dc_target_ = nullptr;

    SelectCallback on_select_;
    StepPageCallback on_step_;

    bool visible_ = false;
    KeyResultPayload last_result_{};
    WinAppConfig last_config_{};
    CaretRectDto last_caret_{};
    CandidateLayoutResult layout_{};
    float dpi_scale_ = 1.0f;
    int32_t hover_index_ = -1;
    bool hover_prev_ = false;
    bool hover_next_ = false;
};

} // namespace zhuo::win
