#include "TrayController.h"

#include "ZhuoBrokerProtocol.h"

#include <d2d1.h>
#include <dwrite.h>

#include <cstring>

namespace zhuo::win {

TrayController::~TrayController() {
    Destroy();
}

HICON TrayController::CreateModeBadgeIcon(bool is_chinese) {
    const int size = 32;
    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = size;
    bmi.bmiHeader.biHeight = -size;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    HBITMAP color_bmp = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    HBITMAP mask_bmp = CreateBitmap(size, size, 1, 1, nullptr);
    HICON icon = nullptr;

    if (color_bmp && mask_bmp && mem && bits) {
        HGDIOBJ old_bmp = SelectObject(mem, color_bmp);
        bool drew_d2d = false;

        ID2D1Factory* d2d = nullptr;
        IDWriteFactory* dwrite = nullptr;
        if (SUCCEEDED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &d2d)) && d2d &&
            SUCCEEDED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown**>(&dwrite))) && dwrite) {
            D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
                D2D1_RENDER_TARGET_TYPE_DEFAULT,
                D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
                96.0f,
                96.0f
            );
            ID2D1DCRenderTarget* rt = nullptr;
            if (SUCCEEDED(d2d->CreateDCRenderTarget(&props, &rt)) && rt) {
                RECT bind_rc{0, 0, size, size};
                if (SUCCEEDED(rt->BindDC(mem, &bind_rc))) {
                    rt->BeginDraw();
                    rt->Clear(D2D1::ColorF(0, 0, 0, 0));
                    const D2D1_COLOR_F bg_col = is_chinese
                        ? D2D1::ColorF(0.06f, 0.45f, 0.92f, 1.0f)
                        : D2D1::ColorF(0.32f, 0.37f, 0.44f, 1.0f);
                    ID2D1SolidColorBrush* bg = nullptr;
                    if (SUCCEEDED(rt->CreateSolidColorBrush(bg_col, &bg)) && bg) {
                        rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(1.0f, 1.0f, 31.0f, 31.0f), 7.0f, 7.0f), bg);
                        bg->Release();
                    }
                    IDWriteTextFormat* fmt = nullptr;
                    if (SUCCEEDED(dwrite->CreateTextFormat(L"Microsoft YaHei UI", nullptr, DWRITE_FONT_WEIGHT_BOLD, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, is_chinese ? 19.0f : 17.5f, L"zh-CN", &fmt)) && fmt) {
                        fmt->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
                        fmt->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
                        ID2D1SolidColorBrush* fg = nullptr;
                        if (SUCCEEDED(rt->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &fg)) && fg) {
                            const wchar_t* glyph = is_chinese ? L"\u4E2D" : L"En";
                            rt->DrawTextW(glyph, static_cast<UINT32>(wcslen(glyph)), fmt, D2D1::RectF(0.0f, 0.0f, 32.0f, 32.0f), fg);
                            fg->Release();
                        }
                        fmt->Release();
                    }
                    if (SUCCEEDED(rt->EndDraw())) {
                        drew_d2d = true;
                    }
                }
                rt->Release();
            }
        }
        if (dwrite) dwrite->Release();
        if (d2d) d2d->Release();

        if (!drew_d2d) {
            const COLORREF bg_rgb = is_chinese ? RGB(26, 115, 232) : RGB(84, 96, 112);
            HBRUSH bg_brush = CreateSolidBrush(bg_rgb);
            HPEN null_pen = static_cast<HPEN>(GetStockObject(NULL_PEN));
            HGDIOBJ old_br = SelectObject(mem, bg_brush);
            HGDIOBJ old_pen = SelectObject(mem, null_pen);
            RoundRect(mem, 1, 1, size - 1, size - 1, 9, 9);
            SelectObject(mem, old_pen);
            SelectObject(mem, old_br);
            DeleteObject(bg_brush);

            SetBkMode(mem, TRANSPARENT);
            SetTextColor(mem, RGB(255, 255, 255));
            HFONT font = CreateFontW(
                20, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
                DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                DEFAULT_PITCH | FF_SWISS, L"Microsoft YaHei UI"
            );
            HGDIOBJ old_font = font ? SelectObject(mem, font) : nullptr;
            RECT rc{0, 0, size, size};
            DrawTextW(mem, is_chinese ? L"\u4E2D" : L"En", -1, &rc, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
            if (old_font) SelectObject(mem, old_font);
            if (font) DeleteObject(font);

            auto* px = static_cast<uint32_t*>(bits);
            for (int i = 0; i < size * size; ++i) {
                if ((px[i] & 0x00FFFFFFu) != 0) {
                    px[i] |= 0xFF000000u;
                }
            }
        }
        SelectObject(mem, old_bmp);

        ICONINFO ii{};
        ii.fIcon = TRUE;
        ii.hbmMask = mask_bmp;
        ii.hbmColor = color_bmp;
        icon = CreateIconIndirect(&ii);
    }

    if (color_bmp) DeleteObject(color_bmp);
    if (mask_bmp) DeleteObject(mask_bmp);
    if (mem) DeleteDC(mem);
    if (screen) ReleaseDC(nullptr, screen);
    return icon;
}

bool TrayController::Create(HINSTANCE hInstance, HWND host_hwnd, CommandCallback on_command) {
    hinstance_ = hInstance;
    host_hwnd_ = host_hwnd;
    on_command_ = std::move(on_command);

    icon_chinese_ = CreateModeBadgeIcon(true);
    icon_english_ = CreateModeBadgeIcon(false);

    std::memset(&nid_, 0, sizeof(nid_));
    nid_.cbSize = sizeof(nid_);
    nid_.hWnd = host_hwnd_;
    nid_.uID = 1;
    nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    nid_.uCallbackMessage = WM_ZHUO_TRAY_CALLBACK;
    nid_.hIcon = icon_chinese_ ? icon_chinese_ : LoadIconW(nullptr, IDI_APPLICATION);
    wcscpy_s(nid_.szTip, L"\u5353\u8F93\u5165\u6CD5 (ZhuoInput)");

    added_ = Shell_NotifyIconW(NIM_ADD, &nid_) == TRUE;
    return added_;
}

void TrayController::Destroy() {
    if (added_) {
        Shell_NotifyIconW(NIM_DELETE, &nid_);
        added_ = false;
    }
    if (icon_chinese_) {
        DestroyIcon(icon_chinese_);
        icon_chinese_ = nullptr;
    }
    if (icon_english_) {
        DestroyIcon(icon_english_);
        icon_english_ = nullptr;
    }
}

void TrayController::UpdateState(const TrayState& state) {
    state_ = state;
    if (!added_) return;
    nid_.hIcon = state_.is_chinese
        ? (icon_chinese_ ? icon_chinese_ : LoadIconW(nullptr, IDI_APPLICATION))
        : (icon_english_ ? icon_english_ : LoadIconW(nullptr, IDI_APPLICATION));
    const std::wstring tip = state_.is_chinese
        ? L"\u5353\u8F93\u5165\u6CD5 - \u4E2D\u6587\u6A21\u5F0F"
        : L"\u5353\u8F93\u5165\u6CD5 - \u82F1\u6587\u6A21\u5F0F";
    wcscpy_s(nid_.szTip, tip.c_str());
    Shell_NotifyIconW(NIM_MODIFY, &nid_);
}

void TrayController::HandleTrayMessage(LPARAM lParam) {
    const UINT evt = LOWORD(static_cast<DWORD>(lParam));
    if (evt == WM_LBUTTONUP) {
        if (on_command_) on_command_(ID_TRAY_TOGGLE_MODE);
    } else if (evt == WM_RBUTTONUP || evt == WM_CONTEXTMENU) {
        ShowContextMenu();
    } else if (evt == WM_LBUTTONDBLCLK) {
        if (on_command_) on_command_(ID_TRAY_PREFERENCES);
    }
}

void TrayController::ShowContextMenu() {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;

    AppendMenuW(menu, MF_STRING, ID_TRAY_TOGGLE_MODE,
        state_.is_chinese ? L"\u5207\u6362\u5230\u82F1\u6587\u6A21\u5F0F (Shift)" : L"\u5207\u6362\u5230\u4E2D\u6587\u6A21\u5F0F (Shift)");
    AppendMenuW(menu, MF_STRING, ID_TRAY_TOGGLE_CHARSET,
        state_.is_traditional ? L"\u5207\u6362\u4E3A\u7B80\u4F53\u4E2D\u6587 (Ctrl+Shift+F)" : L"\u5207\u6362\u4E3A\u7E41\u4F53\u4E2D\u6587 (Ctrl+Shift+F)");
    AppendMenuW(menu, MF_STRING, ID_TRAY_TOGGLE_PUNCT,
        state_.is_chinese_punct ? L"\u5207\u6362\u4E3A\u82F1\u6587\u6807\u70B9 (Ctrl+.)" : L"\u5207\u6362\u4E3A\u4E2D\u6587\u6807\u70B9 (Ctrl+.)");
    AppendMenuW(menu, MF_STRING, ID_TRAY_TOGGLE_ORIENT,
        state_.is_vertical ? L"\u5019\u9009\u7A97\uFF1A\u5207\u6362\u4E3A\u6A2A\u6392" : L"\u5019\u9009\u7A97\uFF1A\u5207\u6362\u4E3A\u7AD6\u6392");
    AppendMenuW(menu, MF_STRING, ID_TRAY_TOGGLE_STATUSBAR,
        state_.show_status_bar ? L"\u9690\u85CF\u684C\u9762\u6D6E\u52A8\u72B6\u6001\u680F" : L"\u663E\u793A\u684C\u9762\u6D6E\u52A8\u72B6\u6001\u680F");

    if (state_.screenshot_enabled) {
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        std::wstring shot_lbl = L"\u622A\u56FE";
        if (!state_.screenshot_hotkey_text.empty()) {
            shot_lbl += L" (" + Utf8ToWide(state_.screenshot_hotkey_text) + L")";
        }
        AppendMenuW(menu, MF_STRING, ID_TRAY_SCREENSHOT, shot_lbl.c_str());
    }

    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, ID_TRAY_IMPORT_LEXICON, L"\u5BFC\u5165\u641C\u72D7\u7EC6\u80DE\u8BCD\u5E93 (.scel) / Rime \u8BCD\u5E93...");
    AppendMenuW(menu, MF_STRING, ID_TRAY_PREFERENCES, L"\u5353\u8F93\u5165\u6CD5\u504F\u597D\u8BBE\u7F6E...");
    std::wstring upd_lbl = L"\u68C0\u67E5\u65B0\u7248\u672C...";
    if (state_.update_ready && !state_.update_version.empty()) {
        upd_lbl = L"\u91CD\u542F\u5E76\u65E0\u611F\u5347\u7EA7\u81F3 v" + Utf8ToWide(state_.update_version);
    } else if (state_.update_available && !state_.update_version.empty()) {
        upd_lbl = L"\u7ACB\u5373\u65E0\u611F\u5347\u7EA7\u81F3 v" + Utf8ToWide(state_.update_version);
    }
    AppendMenuW(menu, MF_STRING, ID_TRAY_CHECK_UPDATE, upd_lbl.c_str());
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, ID_TRAY_QUIT, L"\u9000\u51FA\u5353\u8F93\u5165\u6CD5\u670D\u52A1");

    POINT pt{};
    GetCursorPos(&pt);
    SetForegroundWindow(host_hwnd_);
    const UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, 0, host_hwnd_, nullptr);
    PostMessageW(host_hwnd_, WM_NULL, 0, 0);
    DestroyMenu(menu);

    if (cmd != 0 && on_command_) {
        on_command_(cmd);
    }
}

} // namespace zhuo::win
