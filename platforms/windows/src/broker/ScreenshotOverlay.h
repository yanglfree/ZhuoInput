#pragma once

#include "ZhuoScreenshotCore.h"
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
#include <string>
#include <vector>

namespace zhuo::win {

bool EncodeBgraBufferToPng(const uint8_t* bgra, uint32_t width, uint32_t height, std::vector<uint8_t>& out_png);

/// Opt-in local WeChat-style screenshot overlay with lazy screen capture and zero idle bitmap retention.
class ScreenshotOverlay {
public:
    struct Callbacks {
        std::function<void()> on_before_capture;
        std::function<void(const std::string& toast)> on_toast;
        std::function<void(const std::string& ink_hex, double ink_width)> on_ink_changed;
    };

    ScreenshotOverlay() = default;
    ~ScreenshotOverlay();

    ScreenshotOverlay(const ScreenshotOverlay&) = delete;
    ScreenshotOverlay& operator=(const ScreenshotOverlay&) = delete;

    bool Initialize(HINSTANCE hInstance, HWND hotkey_host_hwnd, Callbacks callbacks);
    void Shutdown();

    void ApplyHotkeyConfig(const WinAppConfig& cfg);
    std::string EffectiveHotkeyString() const;
    std::string RegistrationWarning() const { return registration_warning_; }
    uint32_t HotkeyId() const { return hotkey_id_; }

    void BeginCapture(const WinAppConfig& cfg);
    void CancelCapture();
    bool IsCapturing() const { return capturing_; }

private:
    enum class DragMode : uint8_t {
        None = 0,
        CreatingSelection,
        MovingSelection,
        ResizingSelection,
        DrawingAnnotation,
    };

    struct ToolbarButton {
        ScreenRectF rect{};
        std::string tooltip;
        int action_id = 0;
        int param = 0;
        bool active = false;
        bool enabled = true;
    };

    struct ToolbarLayout {
        ScreenRectF bar_rect{};
        std::vector<ToolbarButton> buttons;
        std::vector<float> separator_xs;
    };

    bool CaptureVirtualDesktop();
    void EnumerateVisibleWindows();
    void ReleaseCaptureBuffers();
    bool EnsureD2D();
    void Render();
    ToolbarLayout BuildToolbarLayout() const;
    void BeginTextEditing(ScreenPointF pos);
    void CommitTextEditor();
    void CancelTextEditor();
    void FinishCapture(bool save_to_file);
    bool ComposeCroppedSelection(std::vector<uint8_t>& out_bgra, uint32_t& out_w, uint32_t& out_h);
    bool CopyBitmapAndPngToClipboard(const uint8_t* bgra, uint32_t w, uint32_t h, const std::vector<uint8_t>& png);
    bool SavePngDialog(const std::vector<uint8_t>& png, std::string* out_filename = nullptr);
    void ShowContextMenu(ScreenPointF pt);
    void RestorePreviousFocus();

    static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    static LRESULT CALLBACK TextEditSubclassProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    LRESULT HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam);

    HINSTANCE hinstance_ = nullptr;
    HWND hotkey_host_hwnd_ = nullptr;
    Callbacks callbacks_{};

    uint32_t hotkey_id_ = 0x5A48;
    bool hotkey_registered_ = false;
    ScreenshotHotkeySpec effective_hotkey_{};
    std::string registration_warning_;

    bool capturing_ = false;
    WinAppConfig config_{};
    HWND prev_fg_hwnd_ = nullptr;
    HWND overlay_hwnd_ = nullptr;
    HWND text_edit_hwnd_ = nullptr;
    WNDPROC text_edit_orig_proc_ = nullptr;
    HFONT text_edit_font_ = nullptr;
    HBRUSH text_edit_brush_ = nullptr;
    ScreenPointF text_edit_pos_{};

    // Captured virtual desktop buffer (freed immediately on EndCapture)
    int32_t vscreen_x_ = 0;
    int32_t vscreen_y_ = 0;
    int32_t vscreen_w_ = 0;
    int32_t vscreen_h_ = 0;
    HDC capture_dc_ = nullptr;
    HBITMAP capture_bmp_ = nullptr;
    uint8_t* capture_bits_ = nullptr;
    std::vector<ScreenRectF> window_rects_;
    ScreenRectF hovered_window_{};

    // Direct2D overlay resources
    ID2D1Factory* d2d_factory_ = nullptr;
    IDWriteFactory* dwrite_factory_ = nullptr;
    ID2D1HwndRenderTarget* rt_ = nullptr;
    ID2D1Bitmap* screen_bitmap_ = nullptr;

    // Interactive state
    ScreenshotDocument doc_{};
    AnnotationTool active_tool_ = AnnotationTool::Select;
    uint32_t active_color_rgba_ = 0xFF3B30FF;
    std::string active_color_hex_ = "FF3B30";
    float active_stroke_width_ = 4.0f;

    ScreenPointF mouse_pos_{-1000.0f, -1000.0f};
    int hover_action_id_ = 0;
    int hover_param_ = 0;
    std::string hover_tooltip_;
    bool has_dragged_ = false;

    DragMode drag_mode_ = DragMode::None;
    SelectionHandle resize_handle_ = SelectionHandle::None;
    ScreenPointF drag_start_{};
    ScreenPointF drag_last_{};
    AnnotationItem draft_annotation_{};
};

} // namespace zhuo::win
