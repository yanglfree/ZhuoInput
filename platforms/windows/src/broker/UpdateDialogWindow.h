#pragma once

#include "ZhuoUpdateCore.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>

#include <functional>

namespace zhuo::win {

class UpdateDialogWindow {
public:
    struct Callbacks {
        std::function<void()> on_start_upgrade;
        std::function<void()> on_check_updates;
        std::function<void()> on_dismiss;
    };

    UpdateDialogWindow() = default;
    ~UpdateDialogWindow();

    UpdateDialogWindow(const UpdateDialogWindow&) = delete;
    UpdateDialogWindow& operator=(const UpdateDialogWindow&) = delete;

    bool Create(HINSTANCE hInstance, Callbacks callbacks);
    void Destroy();

    void Show(const UpdateStateSnapshot& snap, bool activate_window);
    void UpdateSnapshot(const UpdateStateSnapshot& snap);
    void Hide();

    bool IsVisible() const { return visible_; }
    HWND Hwnd() const { return hwnd_; }

    static void PaintIntoTarget(
        ID2D1RenderTarget* rt,
        IDWriteFactory* dwrite,
        const UpdateDialogLayout& layout,
        const UpdateStateSnapshot& snap,
        bool hover_close,
        bool hover_primary,
        bool hover_secondary,
        float scroll_y,
        float indeterminate_phase
    );

private:
    bool EnsureD2D();
    void RenderAndPresent(bool recenter, bool activate_window);
    void SyncAnimationTimer();
    void TriggerPrimaryAction();
    static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    LRESULT HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam);

    HWND hwnd_ = nullptr;
    Callbacks callbacks_{};

    ID2D1Factory* d2d_factory_ = nullptr;
    IDWriteFactory* dwrite_factory_ = nullptr;
    ID2D1DCRenderTarget* dc_target_ = nullptr;

    UpdateStateSnapshot snapshot_{};
    UpdateDialogLayout layout_{};
    bool visible_ = false;
    bool has_custom_pos_ = false;
    int32_t wnd_x_ = 0;
    int32_t wnd_y_ = 0;
    float dpi_scale_ = 1.0f;

    bool hover_close_ = false;
    bool hover_primary_ = false;
    bool hover_secondary_ = false;
    bool dragging_ = false;
    POINT drag_start_cursor_{};
    int32_t drag_start_x_ = 0;
    int32_t drag_start_y_ = 0;
    float scroll_y_ = 0.0f;
    float max_scroll_y_ = 0.0f;
    float indeterminate_phase_ = 0.0f;
    bool anim_timer_active_ = false;
};

} // namespace zhuo::win
