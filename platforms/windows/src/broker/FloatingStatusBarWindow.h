#pragma once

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

/// Non-activating Sogou-style floating desktop toolbar rendered with Direct2D + DirectWrite.
/// Auto-shows when ZhuoInput TIP is active and hides when switching away to another IME.
class FloatingStatusBarWindow {
public:
    struct Callbacks {
        std::function<void(StatusBarButtonId)> on_button_clicked;
        std::function<void(int32_t x, int32_t y)> on_position_saved;
        std::function<void(POINT screen_pt)> on_context_menu;
    };

    FloatingStatusBarWindow() = default;
    ~FloatingStatusBarWindow();

    FloatingStatusBarWindow(const FloatingStatusBarWindow&) = delete;
    FloatingStatusBarWindow& operator=(const FloatingStatusBarWindow&) = delete;

    bool Create(HINSTANCE hInstance, Callbacks callbacks);
    void Destroy();

    void ShowOrUpdate(const StatusBarVisualState& state, const WinAppConfig& cfg);
    void Hide();
    bool IsVisible() const { return visible_; }
    HWND Hwnd() const { return hwnd_; }

    StatusBarLayoutResult ComputeDWriteLayout(const StatusBarVisualState& state) const;
    void PaintTarget(ID2D1RenderTarget* rt, const CandidatePalette& palette);

private:
    bool EnsureD2D();
    void RenderAndPresent(bool keep_current_position);
    static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    LRESULT HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam);

    HWND hwnd_ = nullptr;
    HWND tooltip_hwnd_ = nullptr;
    ID2D1Factory* d2d_factory_ = nullptr;
    IDWriteFactory* dwrite_factory_ = nullptr;
    ID2D1DCRenderTarget* dc_target_ = nullptr;

    Callbacks callbacks_{};
    StatusBarVisualState state_{};
    WinAppConfig config_{};
    StatusBarLayoutResult layout_{};

    float dpi_scale_ = 1.0f;
    bool visible_ = false;
    StatusBarButtonId hover_btn_ = StatusBarButtonId::None;
    StatusBarButtonId pressed_btn_ = StatusBarButtonId::None;
    StatusBarButtonId tooltip_btn_ = StatusBarButtonId::None;
    bool mouse_captured_ = false;
    bool dragging_ = false;
    POINT drag_start_cursor_{};
    POINT drag_start_wnd_{};
    void UpdateTooltipForHover(StatusBarButtonId btn);
};

} // namespace zhuo::win
