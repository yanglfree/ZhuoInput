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
    using ToggleExpandCallback = std::function<void()>;
    using ChangeFilterCallback = std::function<void(CandidateGridFilter filter)>;
    using SelectGlobalCallback = std::function<void(uint32_t global_index)>;
    using ScrollGridCallback = std::function<void(int32_t delta_rows)>;
    using ScrollToRowCallback = std::function<void(int32_t target_row)>;

    struct Callbacks {
        SelectCallback on_select;
        StepPageCallback on_step;
        ToggleExpandCallback on_toggle_expand;
        ChangeFilterCallback on_change_filter;
        SelectGlobalCallback on_select_global;
        ScrollGridCallback on_scroll_grid;
        ScrollToRowCallback on_scroll_to_row;
    };

    CandidateWindow() = default;
    ~CandidateWindow();

    CandidateWindow(const CandidateWindow&) = delete;
    CandidateWindow& operator=(const CandidateWindow&) = delete;

    bool Create(HINSTANCE hInstance, SelectCallback on_select, StepPageCallback on_step);
    bool Create(HINSTANCE hInstance, Callbacks callbacks);
    void Destroy();

    void ShowOrUpdate(const KeyResultPayload& res, const CaretRectDto& caret_rect, const WinAppConfig& cfg);
    void ShowOrUpdate(
        const KeyResultPayload& res,
        const ExpandedGridState& expanded_grid,
        const CaretRectDto& caret_rect,
        const WinAppConfig& cfg
    );
    void RefreshAppearanceIfVisible(const WinAppConfig& cfg);
    void Hide();
    bool IsVisible() const { return visible_; }
    HWND Hwnd() const { return hwnd_; }

    static void DrawSoftShadow(
        ID2D1RenderTarget* rt,
        float width,
        float height,
        float corner_radius
    );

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
        bool hover_expand,
        bool has_prev,
        bool has_next
    );

    static void PaintExpandedIntoTarget(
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
    );

    static CandidateLayoutResult ComputeDWriteLayout(
        IDWriteFactory* dwrite,
        const KeyResultPayload& res,
        CandidateOrientationPref orientation,
        float font_size
    );

    static ExpandedGridLayoutResult ComputeExpandedDWriteLayout(
        IDWriteFactory* dwrite,
        const KeyResultPayload& res,
        const ExpandedGridState& state,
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

    Callbacks callbacks_{};

    bool visible_ = false;
    KeyResultPayload last_result_{};
    ExpandedGridState last_expanded_{};
    WinAppConfig last_config_{};
    CaretRectDto last_caret_{};
    CandidateLayoutResult layout_{};
    ExpandedGridLayoutResult expanded_layout_{};
    float dpi_scale_ = 1.0f;

    int32_t hover_index_ = -1;
    bool hover_prev_ = false;
    bool hover_next_ = false;
    bool hover_expand_ = false;

    int32_t hover_grid_index_ = -1;
    bool hover_filter_all_ = false;
    bool hover_filter_single_ = false;
    bool hover_collapse_ = false;
};

} // namespace zhuo::win
