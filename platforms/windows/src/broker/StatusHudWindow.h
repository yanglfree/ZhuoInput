#pragma once

#include "ZhuoBrokerProtocol.h"
#include "ZhuoCandidateLayout.h"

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
#include <string>

namespace zhuo::win {

class StatusHudWindow {
public:
    StatusHudWindow() = default;
    ~StatusHudWindow();

    StatusHudWindow(const StatusHudWindow&) = delete;
    StatusHudWindow& operator=(const StatusHudWindow&) = delete;

    bool Create(HINSTANCE hInstance);
    void Destroy();

    void ShowBadge(const std::string& badge, const CaretRectDto& caret_rect, uint32_t duration_ms = 1100);
    void ShowBottomToast(const std::string& message, uint32_t duration_ms = 1600);
    void Hide();

private:
    bool EnsureD2D();
    void Present(const std::string& text, const CaretRectDto& caret_rect, bool bottom_toast, uint32_t duration_ms);
    static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);

    HWND hwnd_ = nullptr;
    ID2D1Factory* d2d_factory_ = nullptr;
    IDWriteFactory* dwrite_factory_ = nullptr;
    ID2D1DCRenderTarget* dc_target_ = nullptr;
};

} // namespace zhuo::win
