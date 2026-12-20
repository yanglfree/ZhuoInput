#include "PreferencesWindow.h"

#include "CandidateWindow.h"
#include "ZhuoBrokerProtocol.h"
#include "ZhuoCandidateLayout.h"

#include <commctrl.h>
#include <commdlg.h>
#include <dwmapi.h>
#include <uxtheme.h>

#include <algorithm>
#include <cstdio>
#include <fstream>
#include <sstream>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef EM_SETCUEBANNER
#define EM_SETCUEBANNER 0x1501
#endif

namespace zhuo::win {

namespace {

enum PrefControlId : WORD {
    IDC_NAV_LIST = 1001,

    IDC_COMBO_SHIFT = 1101,
    IDC_COMBO_PAGESIZE = 1102,
    IDC_CHK_HUD = 1103,
    IDC_CHK_AUTOSTART = 1104,
    IDC_LIST_APPS = 1105,
    IDC_EDIT_APP = 1106,
    IDC_BTN_ADD_APP = 1107,
    IDC_BTN_DEL_APP = 1108,
    IDC_CHK_STATUSBAR = 1109,
    IDC_CHK_AUTOUPDATE = 1110,
    IDC_BTN_UPDATE_ACTION = 1111,

    IDC_COMBO_SCHEMA = 1201,
    IDC_CHK_FUZZY_BASE = 1210, // 1210..1221

    IDC_CHK_SMART_PUNCT = 1301,
    IDC_CHK_ABBREV = 1302,
    IDC_CHK_TYPO = 1303,
    IDC_CHK_VMODE = 1304,
    IDC_CHK_MACROS = 1305,
    IDC_CHK_CAMEL = 1306,
    IDC_CHK_ENGLISH = 1307,

    IDC_BTN_IMPORT_LEX = 1401,
    IDC_BTN_EXPORT_LEX = 1402,
    IDC_BTN_RESET_LEX = 1403,

    IDC_EDIT_PHRASE_CODE = 1501,
    IDC_EDIT_PHRASE_TEXT = 1502,
    IDC_BTN_ADD_PHRASE = 1503,
    IDC_LIST_PHRASES = 1504,
    IDC_BTN_DEL_PHRASE = 1505,

    IDC_COMBO_ORIENT = 1601,
    IDC_COMBO_THEME = 1602,
    IDC_SLIDER_FONT = 1603,
    IDC_COMBO_ARROW = 1604,

    IDC_CHK_SHOT_ENABLED = 1701,
    IDC_EDIT_SHOT_HOTKEY = 1702,
    IDC_BTN_SHOT_DEFAULT = 1703,
    IDC_BTN_SHOT_NOW = 1704,
    IDC_COMBO_SHOT_ACTION = 1705,
    IDC_CHK_SHOT_HIGHLIGHT = 1706,
    IDC_CHK_SHOT_SOUND = 1707,
};

constexpr const wchar_t* kRunRegKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t* kRunRegValue = L"ZhuoInputBroker";

int ScalePx(int dip, float scale) {
    return static_cast<int>(dip * scale + 0.5f);
}

void EnableDarkUxThemeForProcessAndWindow(HWND hwnd, bool dark) {
    HMODULE ux = GetModuleHandleW(L"uxtheme.dll");
    if (!ux) ux = LoadLibraryW(L"uxtheme.dll");
    if (ux) {
        using SetPreferredAppModeFn = int(WINAPI*)(int);
        using AllowDarkModeForWindowFn = BOOL(WINAPI*)(HWND, BOOL);
        using RefreshImmersiveFn = void(WINAPI*)();
        if (auto set_mode = reinterpret_cast<SetPreferredAppModeFn>(GetProcAddress(ux, MAKEINTRESOURCEA(135)))) {
            set_mode(dark ? 2 /*ForceDark*/ : 3 /*ForceLight*/);
        }
        if (auto refresh = reinterpret_cast<RefreshImmersiveFn>(GetProcAddress(ux, MAKEINTRESOURCEA(104)))) {
            refresh();
        }
        if (hwnd) {
            if (auto allow_win = reinterpret_cast<AllowDarkModeForWindowFn>(GetProcAddress(ux, MAKEINTRESOURCEA(133)))) {
                allow_win(hwnd, dark ? TRUE : FALSE);
            }
        }
    }
}
void ApplyFontRecursive(HWND parent, HFONT font) {
    EnumChildWindows(
        parent,
        [](HWND child, LPARAM lp) -> BOOL {
            SendMessageW(child, WM_SETFONT, static_cast<WPARAM>(lp), TRUE);
            return TRUE;
        },
        reinterpret_cast<LPARAM>(font)
    );
}

std::wstring GetWindowTextStr(HWND hwnd) {
    const int len = GetWindowTextLengthW(hwnd);
    if (len <= 0) return {};
    std::wstring buf(static_cast<size_t>(len) + 1, L'\0');
    GetWindowTextW(hwnd, buf.data(), len + 1);
    buf.resize(static_cast<size_t>(len));
    return buf;
}

std::string ExtractJsonStringField(const std::string& json, const char* key) {
    const std::string pat = std::string("\"") + key + "\"";
    size_t pos = json.find(pat);
    if (pos == std::string::npos) return {};
    pos = json.find(':', pos + pat.size());
    if (pos == std::string::npos) return {};
    pos = json.find('"', pos + 1);
    if (pos == std::string::npos) return {};
    ++pos;
    std::string out;
    while (pos < json.size()) {
        const char ch = json[pos++];
        if (ch == '"') break;
        if (ch == '\\' && pos < json.size()) {
            const char esc = json[pos++];
            switch (esc) {
                case '"': out.push_back('"'); break;
                case '\\': out.push_back('\\'); break;
                case '/': out.push_back('/'); break;
                case 'n': out.push_back('\n'); break;
                case 't': out.push_back('\t'); break;
                default: out.push_back(esc); break;
            }
        } else {
            out.push_back(ch);
        }
    }
    return out;
}

int ExtractJsonIntField(const std::string& json, const char* key) {
    const std::string pat = std::string("\"") + key + "\"";
    size_t pos = json.find(pat);
    if (pos == std::string::npos) return 0;
    pos = json.find(':', pos + pat.size());
    if (pos == std::string::npos) return 0;
    ++pos;
    while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t')) ++pos;
    int val = 0;
    while (pos < json.size() && json[pos] >= '0' && json[pos] <= '9') {
        val = val * 10 + (json[pos] - '0');
        ++pos;
    }
    return val;
}

std::string FormatFriendlyImportStatus(const std::string& reply_json) {
    if (reply_json.find("\"ok\":true") != std::string::npos) {
        std::string title = ExtractJsonStringField(reply_json, "title");
        if (title.empty()) title = "\xE8\xAF\x8D\xE5\xBA\x93";
        const int count = ExtractJsonIntField(reply_json, "importedCount");
        return "\xE5\xB7\xB2\xE5\xAF\xBC\xE5\x85\xA5\xE3\x80\x8A" + title + "\xE3\x80\x8B\xE5\x85\xB1 " + std::to_string(count) + " \xE6\x9D\xA1\xE8\xAF\x8D\xE6\x9D\xA1";
    }
    std::string err = ExtractJsonStringField(reply_json, "error");
    if (err.empty()) err = reply_json;
    return "\xE5\xAF\xBC\xE5\x85\xA5\xE5\xA4\xB1\xE8\xB4\xA5\xEF\xBC\x9A" + err;
}

void DrawRoundedRectGdi(HDC hdc, RECT rc, int radius, COLORREF fill, COLORREF border) {
    HBRUSH br = CreateSolidBrush(fill);
    HPEN pen = CreatePen(PS_SOLID, 1, border);
    HGDIOBJ old_br = SelectObject(hdc, br);
    HGDIOBJ old_pen = SelectObject(hdc, pen);
    RoundRect(hdc, rc.left, rc.top, rc.right, rc.bottom, radius * 2, radius * 2);
    SelectObject(hdc, old_pen);
    SelectObject(hdc, old_br);
    DeleteObject(pen);
    DeleteObject(br);
}

void DrawSidebarVectorIcon(HDC hdc, int tab_idx, int cx, int cy, COLORREF col) {
    HPEN pen = CreatePen(PS_SOLID, 1, col);
    HGDIOBJ old_pen = SelectObject(hdc, pen);
    HGDIOBJ old_br = SelectObject(hdc, GetStockObject(NULL_BRUSH));
    switch (tab_idx) {
        case 0: // General: gear ring
            Ellipse(hdc, cx - 5, cy - 5, cx + 6, cy + 6);
            Ellipse(hdc, cx - 2, cy - 2, cx + 3, cy + 3);
            MoveToEx(hdc, cx, cy - 7, nullptr); LineTo(hdc, cx, cy - 5);
            MoveToEx(hdc, cx, cy + 5, nullptr); LineTo(hdc, cx, cy + 8);
            MoveToEx(hdc, cx - 7, cy, nullptr); LineTo(hdc, cx - 5, cy);
            MoveToEx(hdc, cx + 5, cy, nullptr); LineTo(hdc, cx + 8, cy);
            break;
        case 1: // Pinyin: book/card
            Rectangle(hdc, cx - 5, cy - 6, cx + 6, cy + 7);
            MoveToEx(hdc, cx - 2, cy - 2, nullptr); LineTo(hdc, cx + 3, cy - 2);
            MoveToEx(hdc, cx - 2, cy + 2, nullptr); LineTo(hdc, cx + 3, cy + 2);
            break;
        case 2: // Smart: sparkle star
            MoveToEx(hdc, cx, cy - 7, nullptr); LineTo(hdc, cx, cy + 8);
            MoveToEx(hdc, cx - 7, cy, nullptr); LineTo(hdc, cx + 8, cy);
            MoveToEx(hdc, cx - 4, cy - 4, nullptr); LineTo(hdc, cx + 5, cy + 5);
            MoveToEx(hdc, cx + 4, cy - 4, nullptr); LineTo(hdc, cx - 5, cy + 5);
            break;
        case 3: // Lexicon: tray & down arrow
            MoveToEx(hdc, cx, cy - 6, nullptr); LineTo(hdc, cx, cy + 2);
            MoveToEx(hdc, cx - 3, cy - 1, nullptr); LineTo(hdc, cx, cy + 2); LineTo(hdc, cx + 4, cy - 2);
            MoveToEx(hdc, cx - 6, cy + 2, nullptr); LineTo(hdc, cx - 6, cy + 6); LineTo(hdc, cx + 6, cy + 6); LineTo(hdc, cx + 6, cy + 1);
            break;
        case 4: // Custom phrases: list + lines
            MoveToEx(hdc, cx - 6, cy - 4, nullptr); LineTo(hdc, cx + 6, cy - 4);
            MoveToEx(hdc, cx - 6, cy, nullptr); LineTo(hdc, cx + 6, cy);
            MoveToEx(hdc, cx - 6, cy + 4, nullptr); LineTo(hdc, cx + 2, cy + 4);
            MoveToEx(hdc, cx + 5, cy + 2, nullptr); LineTo(hdc, cx + 5, cy + 7);
            MoveToEx(hdc, cx + 3, cy + 4, nullptr); LineTo(hdc, cx + 8, cy + 4);
            break;
        case 5: // Appearance: window palette
            RoundRect(hdc, cx - 6, cy - 5, cx + 7, cy + 6, 3, 3);
            MoveToEx(hdc, cx - 6, cy - 1, nullptr); LineTo(hdc, cx + 7, cy - 1);
            Ellipse(hdc, cx - 3, cy + 1, cx, cy + 4);
            Ellipse(hdc, cx + 1, cy + 1, cx + 4, cy + 4);
            break;
        case 6: // Screenshot: viewfinder
            MoveToEx(hdc, cx - 6, cy - 2, nullptr); LineTo(hdc, cx - 6, cy - 6); LineTo(hdc, cx - 2, cy - 6);
            MoveToEx(hdc, cx + 2, cy - 6, nullptr); LineTo(hdc, cx + 6, cy - 6); LineTo(hdc, cx + 6, cy - 2);
            MoveToEx(hdc, cx - 6, cy + 2, nullptr); LineTo(hdc, cx - 6, cy + 6); LineTo(hdc, cx - 2, cy + 6);
            MoveToEx(hdc, cx + 2, cy + 6, nullptr); LineTo(hdc, cx + 6, cy + 6); LineTo(hdc, cx + 6, cy + 2);
            Ellipse(hdc, cx - 2, cy - 2, cx + 3, cy + 3);
            break;
    }
    SelectObject(hdc, old_br);
    SelectObject(hdc, old_pen);
    DeleteObject(pen);
}

} // namespace

PreferencesWindow::~PreferencesWindow() {
    Destroy();
}

void PreferencesWindow::UpdateThemeResources() {
    dark_mode_ = IsWindowsSystemDarkMode();
    if (canvas_brush_) { DeleteObject(canvas_brush_); canvas_brush_ = nullptr; }
    if (sidebar_brush_) { DeleteObject(sidebar_brush_); sidebar_brush_ = nullptr; }
    if (card_brush_) { DeleteObject(card_brush_); card_brush_ = nullptr; }
    if (input_brush_) { DeleteObject(input_brush_); input_brush_ = nullptr; }

    canvas_brush_ = CreateSolidBrush(dark_mode_ ? RGB(23, 25, 32) : RGB(255, 255, 255));
    sidebar_brush_ = CreateSolidBrush(dark_mode_ ? RGB(30, 32, 40) : RGB(243, 244, 247));
    card_brush_ = CreateSolidBrush(dark_mode_ ? RGB(34, 37, 47) : RGB(247, 248, 250));
    input_brush_ = CreateSolidBrush(dark_mode_ ? RGB(42, 46, 58) : RGB(255, 255, 255));

    if (hwnd_) {
        EnableDarkUxThemeForProcessAndWindow(hwnd_, dark_mode_);
        const BOOL dark_attr = dark_mode_ ? TRUE : FALSE;
        DwmSetWindowAttribute(hwnd_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark_attr, sizeof(dark_attr));
    }
}

bool PreferencesWindow::Create(HINSTANCE hInstance, BrokerSessionManager* manager, Callbacks callbacks) {
    hinstance_ = hInstance;
    manager_ = manager;
    callbacks_ = std::move(callbacks);

    UpdateThemeResources();

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = &PreferencesWindow::WndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = canvas_brush_;
    wc.lpszClassName = L"ZhuoPreferencesWnd";
    RegisterClassExW(&wc);

    WNDCLASSEXW pwc{};
    pwc.cbSize = sizeof(pwc);
    pwc.style = CS_HREDRAW | CS_VREDRAW;
    pwc.lpfnWndProc = &PreferencesWindow::PreviewWndProc;
    pwc.hInstance = hInstance;
    pwc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    pwc.lpszClassName = L"ZhuoPrefPreviewWnd";
    RegisterClassExW(&pwc);

    WNDCLASSEXW pgwc{};
    pgwc.cbSize = sizeof(pgwc);
    pgwc.style = CS_HREDRAW | CS_VREDRAW;
    pgwc.lpfnWndProc = &PreferencesWindow::PageWndProc;
    pgwc.hInstance = hInstance;
    pgwc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    pgwc.lpszClassName = L"ZhuoPrefPagePanel";
    RegisterClassExW(&pgwc);

    WNDCLASSEXW hk_wc{};
    hk_wc.cbSize = sizeof(hk_wc);
    hk_wc.style = CS_HREDRAW | CS_VREDRAW;
    hk_wc.lpfnWndProc = &PreferencesWindow::HotkeyRecorderProc;
    hk_wc.hInstance = hInstance;
    hk_wc.hCursor = LoadCursorW(nullptr, IDC_HAND);
    hk_wc.lpszClassName = L"ZhuoHotkeyRecorderCtrl";
    RegisterClassExW(&hk_wc);

    hwnd_ = CreateWindowExW(
        0,
        wc.lpszClassName,
        L"\u5353\u8F93\u5165\u6CD5\u504F\u597D\u8BBE\u7F6E",
        (WS_OVERLAPPEDWINDOW & ~WS_MAXIMIZEBOX & ~WS_THICKFRAME) | WS_CLIPCHILDREN,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        820,
        610,
        nullptr,
        nullptr,
        hInstance,
        this
    );
    if (!hwnd_) return false;

    const BOOL dark_attr = dark_mode_ ? TRUE : FALSE;
    EnableDarkUxThemeForProcessAndWindow(hwnd_, dark_mode_);
    DwmSetWindowAttribute(hwnd_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark_attr, sizeof(dark_attr));

    const UINT dpi = GetDpiForWindow(hwnd_);
    dpi_scale_ = dpi > 0 ? (static_cast<float>(dpi) / 96.0f) : 1.0f;
    const int win_w = ScalePx(820, dpi_scale_);
    const int win_h = ScalePx(610, dpi_scale_);

    RECT work_rc{};
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_rc, 0);
    const int wx = work_rc.left + ((work_rc.right - work_rc.left) - win_w) / 2;
    const int wy = work_rc.top + ((work_rc.bottom - work_rc.top) - win_h) / 2;
    SetWindowPos(hwnd_, nullptr, wx, wy, win_w, win_h, SWP_NOZORDER);

    ui_font_ = CreateFontW(
        -ScalePx(13, dpi_scale_), 0, 0, 0, FW_REGULAR, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_SWISS, L"Microsoft YaHei UI"
    );
    small_font_ = CreateFontW(
        -ScalePx(12, dpi_scale_), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_SWISS, L"Microsoft YaHei UI"
    );
    title_font_ = CreateFontW(
        -ScalePx(20, dpi_scale_), 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_SWISS, L"Microsoft YaHei UI"
    );
    mono_font_ = CreateFontW(
        -ScalePx(13, dpi_scale_), 0, 0, 0, FW_REGULAR, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        FIXED_PITCH | FF_MODERN, L"Consolas"
    );

    D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &d2d_factory_);
    DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown**>(&dwrite_factory_));

    BuildControls();
    LoadFromManager();
    SwitchTab(PrefTab::General);
    return true;
}

void PreferencesWindow::Destroy() {
    shutting_down_ = true;
    if (preview_rt_) {
        preview_rt_->Release();
        preview_rt_ = nullptr;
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
    if (ui_font_) { DeleteObject(ui_font_); ui_font_ = nullptr; }
    if (small_font_) { DeleteObject(small_font_); small_font_ = nullptr; }
    if (title_font_) { DeleteObject(title_font_); title_font_ = nullptr; }
    if (mono_font_) { DeleteObject(mono_font_); mono_font_ = nullptr; }
    if (canvas_brush_) { DeleteObject(canvas_brush_); canvas_brush_ = nullptr; }
    if (sidebar_brush_) { DeleteObject(sidebar_brush_); sidebar_brush_ = nullptr; }
    if (card_brush_) { DeleteObject(card_brush_); card_brush_ = nullptr; }
    if (input_brush_) { DeleteObject(input_brush_); input_brush_ = nullptr; }
}

void PreferencesWindow::Show(PrefTab initial_tab) {
    if (!hwnd_) return;
    const bool prev_dark = dark_mode_;
    if (IsWindowsSystemDarkMode() != prev_dark) {
        UpdateThemeResources();
        InvalidateRect(hwnd_, nullptr, TRUE);
        for (int i = 0; i < 7; ++i) {
            if (page_panels_[i]) InvalidateRect(page_panels_[i], nullptr, TRUE);
        }
    }
    LoadFromManager();
    SwitchTab(initial_tab);
    RefreshStatsAndStatus();
    ShowWindow(hwnd_, SW_SHOWNORMAL);
    SetForegroundWindow(hwnd_);
}

void PreferencesWindow::ShowImportDialog() {
    Show(PrefTab::Lexicon);
    ImportLexiconFromPathDialog();
}

void PreferencesWindow::BuildControls() {
    RECT cr{};
    GetClientRect(hwnd_, &cr);
    const int nav_w = ScalePx(190, dpi_scale_);
    const int page_x = nav_w + ScalePx(1, dpi_scale_);
    const int page_w = cr.right - page_x;
    const int page_h = cr.bottom;

    nav_list_ = CreateWindowExW(
        0,
        L"LISTBOX",
        L"",
        WS_CHILD | WS_VISIBLE | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS,
        0,
        ScalePx(12, dpi_scale_),
        nav_w,
        cr.bottom - ScalePx(24, dpi_scale_),
        hwnd_,
        reinterpret_cast<HMENU>(IDC_NAV_LIST),
        hinstance_,
        nullptr
    );
    SendMessageW(nav_list_, LB_SETITEMHEIGHT, 0, ScalePx(36, dpi_scale_));

    const wchar_t* tabs[] = {
        L"\u5E38\u89C4",
        L"\u62FC\u97F3\u4E0E\u53CC\u62FC",
        L"\u667A\u80FD\u8F93\u5165",
        L"\u8BCD\u5E93\u4E0E\u8FC1\u79FB",
        L"\u81EA\u5B9A\u4E49\u77ED\u8BED",
        L"\u5916\u89C2\u4E0E\u5FEB\u6377\u952E",
        L"\u622A\u56FE",
    };
    for (const auto* t : tabs) {
        SendMessageW(nav_list_, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(t));
    }

    for (int i = 0; i < 7; ++i) {
        page_panels_[i] = CreateWindowExW(
            0,
            L"ZhuoPrefPagePanel",
            L"",
            WS_CHILD | WS_CLIPCHILDREN,
            page_x,
            0,
            page_w,
            page_h,
            hwnd_,
            reinterpret_cast<HMENU>(static_cast<INT_PTR>(i)),
            hinstance_,
            this
        );
        page_cards_[i].clear();
    }

    auto s = [this](int dip) { return ScalePx(dip, dpi_scale_); };
    auto add_card = [&](int tab_idx, int x, int y, int w, int h, const wchar_t* title) {
        page_cards_[tab_idx].push_back(PrefCardBox{x, y, w, h, title ? title : L""});
    };
    auto mk_title = [&](HWND p, const wchar_t* txt) {
        HWND h = CreateWindowW(L"STATIC", txt, WS_CHILD | WS_VISIBLE, s(24), s(18), s(400), s(30), p, nullptr, hinstance_, nullptr);
        SendMessageW(h, WM_SETFONT, reinterpret_cast<WPARAM>(title_font_), TRUE);
        return h;
    };
    auto mk_label = [&](HWND p, const wchar_t* txt, int x, int y, int w, int h) -> HWND {
        return CreateWindowW(L"STATIC", txt, WS_CHILD | WS_VISIBLE, s(x), s(y), s(w), s(h), p, nullptr, hinstance_, nullptr);
    };
    auto mk_check = [&](HWND p, const wchar_t* txt, int x, int y, int w, WORD id) -> HWND {
        return CreateWindowW(L"BUTTON", txt, WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, s(x), s(y), s(w), s(22), p, reinterpret_cast<HMENU>(id), hinstance_, nullptr);
    };
    auto mk_combo = [&](HWND p, int x, int y, int w, WORD id) -> HWND {
        return CreateWindowW(L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | CBS_DROPDOWNLIST | WS_VSCROLL, s(x), s(y), s(w), s(200), p, reinterpret_cast<HMENU>(id), hinstance_, nullptr);
    };
    auto mk_btn = [&](HWND p, const wchar_t* txt, int x, int y, int w, int h, WORD id) -> HWND {
        return CreateWindowW(L"BUTTON", txt, WS_CHILD | WS_VISIBLE | BS_OWNERDRAW | WS_TABSTOP, s(x), s(y), s(w), s(h), p, reinterpret_cast<HMENU>(id), hinstance_, nullptr);
    };

    const int card_x = 24;
    const int card_w = 576;

    // Page 0: General
    {
        HWND p = page_panels_[0];
        mk_title(p, L"\u5E38\u89C4\u8BBE\u7F6E");
        add_card(0, card_x, 82, card_w, 224, L"\u8F93\u5165\u4E0E\u5207\u6362");

        mk_label(p, L"\u6309 Shift \u5207\u6362\u4E2D\u82F1\u6587\u65F6\uFF1A", 40, 98, 175, 22);
        combo_shift_ = mk_combo(p, 220, 94, 250, IDC_COMBO_SHIFT);
        SendMessageW(combo_shift_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u4E0A\u5C4F\u5DF2\u8F93\u5165\u82F1\u6587\u5E76\u5207\u6362"));
        SendMessageW(combo_shift_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u4E0A\u5C4F\u9996\u5019\u9009\u4E2D\u6587\u5E76\u5207\u6362"));
        SendMessageW(combo_shift_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6E05\u7A7A\u672A\u4E0A\u5C4F\u5B57\u6BCD\u5E76\u5207\u6362"));

        mk_label(p, L"\u6BCF\u9875\u5019\u9009\u8BCD\u4E2A\u6570\uFF1A", 40, 130, 175, 22);
        combo_page_size_ = mk_combo(p, 220, 126, 80, IDC_COMBO_PAGESIZE);
        for (int n = 5; n <= 9; ++n) {
            const std::wstring ns = std::to_wstring(n);
            SendMessageW(combo_page_size_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(ns.c_str()));
        }

        chk_hud_ = mk_check(p, L"\u5207\u6362\u4E2D/\u82F1\u6216\u7B80/\u7E41\u65F6\u663E\u793A\u6D6E\u52A8\u63D0\u793A\u5FBD\u6807", 40, 160, 480, IDC_CHK_HUD);
        chk_statusbar_ = mk_check(p, L"\u663E\u793A\u684C\u9762\u6D6E\u52A8\u72B6\u6001\u680F\uFF08\u5207\u6362\u5230\u5353\u8F93\u5165\u6CD5\u65F6\u5F39\u51FA\u5FEB\u6377\u5DE5\u5177\u6761\uFF09", 40, 188, 520, IDC_CHK_STATUSBAR);
        chk_autostart_ = mk_check(p, L"\u767B\u5F55 Windows \u65F6\u81EA\u52A8\u542F\u52A8 ZhuoBroker \u540E\u53F0\u670D\u52A1", 40, 216, 480, IDC_CHK_AUTOSTART);
        chk_autoupdate_ = mk_check(p, L"\u81EA\u52A8\u68C0\u6D4B\u65B0\u7248\u672C\uFF08\u53D1\u73B0\u65B0\u7248\u65F6\u5728\u72B6\u6001\u680F\u63D0\u793A\u5E76\u652F\u6301\u65E0\u611F\u5347\u7EA7\uFF09", 40, 244, 520, IDC_CHK_AUTOUPDATE);

        lbl_update_status_ = mk_label(p, L"\u5F53\u524D\u7248\u672C v0.2.1", 40, 276, 400, 22);
        btn_update_action_ = mk_btn(p, L"\u68C0\u67E5\u66F4\u65B0", 458, 271, 124, 26, IDC_BTN_UPDATE_ACTION);

        add_card(0, card_x, 340, card_w, 210, L"\u5206\u5E94\u7528\u81EA\u52A8\u5207\u6362\u82F1\u6587\u6A21\u5F0F\uFF08\u8FDB\u7A0B\u540D\uFF0C\u5982 WindowsTerminal.exe / Code.exe\uFF09");
        list_apps_ = CreateWindowExW(0, L"LISTBOX", L"", WS_CHILD | WS_VISIBLE | WS_BORDER | WS_VSCROLL | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS, s(40), s(356), s(430), s(142), p, reinterpret_cast<HMENU>(IDC_LIST_APPS), hinstance_, nullptr);
        SendMessageW(list_apps_, LB_SETITEMHEIGHT, 0, s(24));
        mk_btn(p, L"\u79FB\u9664\u9009\u4E2D", 482, 356, 100, 28, IDC_BTN_DEL_APP);

        edit_app_ = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_BORDER | ES_AUTOHSCROLL, s(40), s(508), s(330), s(26), p, reinterpret_cast<HMENU>(IDC_EDIT_APP), hinstance_, nullptr);
        SendMessageW(edit_app_, EM_SETCUEBANNER, TRUE, reinterpret_cast<LPARAM>(L"\u4F8B\u5982 Code.exe"));
        mk_btn(p, L"\u6DFB\u52A0", 382, 508, 88, 26, IDC_BTN_ADD_APP);
    }

    // Page 1: Pinyin & Fuzzy
    {
        HWND p = page_panels_[1];
        mk_title(p, L"\u62FC\u97F3\u4E0E\u53CC\u62FC");
        add_card(1, card_x, 82, card_w, 58, L"\u8F93\u5165\u65B9\u6848");
        mk_label(p, L"\u62FC\u97F3\u65B9\u6848\uFF1A", 40, 102, 110, 22);
        combo_schema_ = mk_combo(p, 155, 98, 230, IDC_COMBO_SCHEMA);
        const wchar_t* schemas[] = {L"\u5168\u62FC", L"\u5C0F\u9E64\u53CC\u62FC", L"\u81EA\u7136\u7801\u53CC\u62FC", L"\u641C\u72D7\u53CC\u62FC", L"\u5FAE\u8F6F\u53CC\u62FC", L"\u667A\u80FDABC\u53CC\u62FC"};
        for (const auto* sc : schemas) SendMessageW(combo_schema_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(sc));

        add_card(1, card_x, 174, card_w, 166, L"\u6A21\u7CCA\u97F3\u8BBE\u7F6E");
        const wchar_t* fuzzy_labels[12] = {
            L"z = zh", L"c = ch", L"s = sh", L"n = l", L"f = h", L"r = l",
            L"k = g", L"an = ang", L"en = eng", L"in = ing", L"ian = iang", L"uan = uang"
        };
        for (int i = 0; i < 12; ++i) {
            const int col = i % 3;
            const int row = i / 3;
            chk_fuzzy_[i] = mk_check(p, fuzzy_labels[i], 42 + col * 180, 192 + row * 34, 160, static_cast<WORD>(IDC_CHK_FUZZY_BASE + i));
        }
    }

    // Page 2: Smart Input
    {
        HWND p = page_panels_[2];
        mk_title(p, L"\u667A\u80FD\u8F93\u5165");
        add_card(2, card_x, 82, card_w, 256, L"\u6548\u7387\u4E0E\u6807\u70B9");
        chk_smart_punct_ = mk_check(p, L"\u667A\u80FD\u6570\u5B57\u6807\u70B9\uFF08\u6570\u5B57\u540E\u7D27\u8DDF . \u6216 : \u4FDD\u6301\u534A\u89D2\uFF0C\u5982 3.14\u300114:30\uFF09", 40, 100, 540, IDC_CHK_SMART_PUNCT);
        chk_abbrev_ = mk_check(p, L"\u542F\u7528\u7B80\u62FC / \u8D85\u7EA7\u7B80\u62FC\uFF08\u5982 sgsrf -> \u641C\u72D7\u8F93\u5165\u6CD5\uFF09", 40, 134, 540, IDC_CHK_ABBREV);
        chk_typo_ = mk_check(p, L"\u667A\u80FD\u62FC\u5199\u7EA0\u9519\uFF08\u81EA\u52A8\u5BB9\u9519\u6309\u952E\u6362\u4F4D\u3001\u8BEF\u89E6\u4E0E\u6F0F\u6309\uFF0C\u5982 ygno -> \u7528\uFF09", 40, 168, 540, IDC_CHK_TYPO);
        chk_vmode_ = mk_check(p, L"\u542F\u7528 v \u6A21\u5F0F\uFF08v12*34 \u8BA1\u7B97\u3001v123.4 \u5927\u5199\u91D1\u989D\u3001vGitHub \u82F1\u6587\u76F4\u901A\uFF09", 40, 202, 540, IDC_CHK_VMODE);
        chk_macros_ = mk_check(p, L"\u542F\u7528\u52A8\u6001\u65E5\u671F\u65F6\u95F4\u5B8F\uFF08rq \u65E5\u671F\u3001sj \u65F6\u95F4\u3001xq \u661F\u671F\uFF09", 40, 236, 540, IDC_CHK_MACROS);
        chk_camel_ = mk_check(p, L"\u9A7C\u5CF0\u82F1\u6587\u81EA\u52A8\u4FDD\u7559\u539F\u8BCD\u5019\u9009", 40, 270, 540, IDC_CHK_CAMEL);
        chk_english_ = mk_check(p, L"\u82F1\u6587\u5019\u9009\u4E0E\u8054\u60F3\uFF08\u8F93\u5165\u7684\u82F1\u6587\u8FDB\u5165\u5019\u9009\u5E76\u8BB0\u5FC6\uFF0C\u5982 wind -> windows\uFF09", 40, 304, 540, IDC_CHK_ENGLISH);
    }

    // Page 3: Lexicon & Migration
    {
        HWND p = page_panels_[3];
        mk_title(p, L"\u8BCD\u5E93\u4E0E\u8FC1\u79FB");
        add_card(3, card_x, 82, card_w, 152, L"\u672C\u5730\u8BCD\u5E93\u7EDF\u8BA1\uFF08\u7EAF\u672C\u5730\u5B58\u50A8\uFF0C\u96F6\u4E91\u7AEF\u4E0A\u4F20\uFF09");
        for (int i = 0; i < 5; ++i) {
            lbl_stats_[i] = mk_label(p, L"...", 42, 98 + i * 26, 520, 22);
        }

        add_card(3, card_x, 268, card_w, 108, L"\u5BFC\u5165\u4E0E\u5907\u4EFD");
        mk_btn(p, L"\u5BFC\u5165\u641C\u72D7 .scel / Rime .yaml / .tsv...", 40, 286, 232, 30, IDC_BTN_IMPORT_LEX);
        mk_btn(p, L"\u5BFC\u51FA\u7528\u6237\u8BCD\u5E93 (.tsv)...", 280, 286, 152, 30, IDC_BTN_EXPORT_LEX);
        mk_btn(p, L"\u6E05\u7A7A\u7528\u6237\u81EA\u5B66\u4E60\u8BB0\u5F55", 440, 286, 144, 30, IDC_BTN_RESET_LEX);
        lbl_lex_status_ = mk_label(p, L"", 40, 326, 540, 38);
    }

    // Page 4: Custom Phrases
    {
        HWND p = page_panels_[4];
        mk_title(p, L"\u81EA\u5B9A\u4E49\u77ED\u8BED");
        add_card(4, card_x, 82, card_w, 58, L"\u65B0\u589E\u77ED\u8BED");
        edit_phrase_code_ = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_BORDER | ES_AUTOHSCROLL, s(40), s(98), s(120), s(26), p, reinterpret_cast<HMENU>(IDC_EDIT_PHRASE_CODE), hinstance_, nullptr);
        SendMessageW(edit_phrase_code_, EM_SETCUEBANNER, TRUE, reinterpret_cast<LPARAM>(L"\u7F29\u5199 (\u5982 yx)"));
        edit_phrase_text_ = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_BORDER | ES_AUTOHSCROLL, s(170), s(98), s(310), s(26), p, reinterpret_cast<HMENU>(IDC_EDIT_PHRASE_TEXT), hinstance_, nullptr);
        SendMessageW(edit_phrase_text_, EM_SETCUEBANNER, TRUE, reinterpret_cast<LPARAM>(L"\u4E0A\u5C4F\u6587\u672C"));
        mk_btn(p, L"\u6DFB\u52A0", 492, 98, 90, 26, IDC_BTN_ADD_PHRASE);

        add_card(4, card_x, 174, card_w, 366, L"\u5DF2\u914D\u7F6E\u77ED\u8BED");
        list_phrases_ = CreateWindowExW(0, L"LISTBOX", L"", WS_CHILD | WS_VISIBLE | WS_BORDER | WS_VSCROLL | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS, s(40), s(192), s(442), s(332), p, reinterpret_cast<HMENU>(IDC_LIST_PHRASES), hinstance_, nullptr);
        SendMessageW(list_phrases_, LB_SETITEMHEIGHT, 0, s(28));
        mk_btn(p, L"\u5220\u9664\u9009\u4E2D", 492, 192, 90, 28, IDC_BTN_DEL_PHRASE);
    }

    // Page 5: Appearance & Shortcuts
    {
        HWND p = page_panels_[5];
        mk_title(p, L"\u5916\u89C2\u4E0E\u5FEB\u6377\u952E");
        add_card(5, card_x, 82, card_w, 286, L"\u5019\u9009\u7A97\u6837\u5F0F");

        mk_label(p, L"\u6392\u5217\u65B9\u5411\uFF1A", 40, 100, 86, 22);
        combo_orient_ = mk_combo(p, 128, 96, 120, IDC_COMBO_ORIENT);
        SendMessageW(combo_orient_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6A2A\u6392"));
        SendMessageW(combo_orient_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u7AD6\u6392"));

        mk_label(p, L"\u4E3B\u9898\u76AE\u80A4\uFF1A", 272, 100, 86, 22);
        combo_theme_ = mk_combo(p, 360, 96, 180, IDC_COMBO_THEME);
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u7CFB\u7EDF\u6BDB\u73BB\u7483"));
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u7ECF\u5178\u84DD\u767D"));
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6DF1\u9083\u58A8\u9ED1"));
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6696\u767D\u62A4\u773C"));

        mk_label(p, L"\u5B57\u4F53\u5927\u5C0F\uFF1A", 40, 138, 86, 22);
        slider_font_ = CreateWindowExW(0, TRACKBAR_CLASSW, L"", WS_CHILD | WS_VISIBLE | TBS_AUTOTICKS, s(128), s(134), s(210), s(28), p, reinterpret_cast<HMENU>(IDC_SLIDER_FONT), hinstance_, nullptr);
        SendMessageW(slider_font_, TBM_SETRANGE, TRUE, MAKELPARAM(12, 22));
        lbl_font_val_ = mk_label(p, L"15 pt", 346, 138, 60, 22);

        mk_label(p, L"\u5B9E\u65F6\u9884\u89C8\uFF1A", 40, 170, 120, 20);
        preview_hwnd_ = CreateWindowExW(0, L"ZhuoPrefPreviewWnd", L"", WS_CHILD | WS_VISIBLE, s(40), s(194), s(544), s(158), p, nullptr, hinstance_, this);

        add_card(5, card_x, 402, card_w, 166, L"\u5E38\u7528\u5FEB\u6377\u952E\u4E0E\u5149\u6807\u5BFC\u822A");
        mk_label(p, L"\u5DE6\u53F3\u65B9\u5411\u952E\uFF1A", 40, 420, 96, 22);
        combo_arrow_ = mk_combo(p, 140, 416, 260, IDC_COMBO_ARROW);
        SendMessageW(combo_arrow_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u79FB\u52A8\u5019\u9009\u9AD8\u4EAE"));
        SendMessageW(combo_arrow_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u5728\u62FC\u97F3\u4E32\u4E2D\u6309\u97F3\u8282\u79FB\u52A8\u5149\u6807"));

        mk_label(
            p,
            L"\x2022 \u5355\u51FB Shift\uFF1A\u4E2D / \u82F1\u6587\u5207\u6362    \x2022 Ctrl + .\uFF1A\u4E2D/\u82F1\u6807\u70B9    \x2022 Ctrl + Shift + F\uFF1A\u7B80/\u7E41\u5207\u6362\n"
            L"\x2022 \u2193 / Tab\uFF1A\u5C55\u5F00\u591A\u884C\u5019\u9009\u7F51\u683C    \x2022 - / = \u6216 [ / ]\uFF1A\u5019\u9009\u8BCD\u7FFB\u9875\n"
            L"\x2022 Alt + \u2190 / \u2192\uFF1A\u9010\u5B57\u6BCD\u79FB\u52A8\u5149\u6807\uFF08Home / End \u8DF3\u81F3\u9996\u5C3E\uFF0CDelete / Backspace \u7F16\u8F91\uFF09\n"
            L"\x2022 Ctrl + Backspace\uFF1A\u5220\u9664/\u5C4F\u853D\u5F53\u524D\u9AD8\u4EAE\u8BCD    \x2022 Enter\uFF1A\u4E0A\u5C4F\u539F\u6587    \x2022 Esc\uFF1A\u6E05\u7A7A\u62FC\u97F3",
            40, 454, 544, 102
        );
    }

    // Page 6: Screenshot
    {
        HWND p = page_panels_[6];
        mk_title(p, L"\u622A\u56FE\uFF08\u4EFF\u5FAE\u4FE1\uFF09");
        add_card(6, card_x, 82, card_w, 134, L"\u5FEB\u6377\u952E");
        chk_shot_enabled_ = mk_check(p, L"\u542F\u7528\u622A\u56FE\u529F\u80FD\uFF08\u5168\u5C40\u5FEB\u6377\u952E\uFF0C\u4EC5\u672C\u5730\u5904\u7406\u3001\u4E0D\u4E0A\u4F20\uFF09", 40, 98, 520, IDC_CHK_SHOT_ENABLED);

        mk_label(p, L"\u622A\u56FE\u5FEB\u6377\u952E\uFF1A", 40, 136, 98, 22);
        edit_shot_hotkey_ = CreateWindowExW(
            0,
            L"ZhuoHotkeyRecorderCtrl",
            L"Ctrl+Alt+A",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP,
            s(142),
            s(132),
            s(158),
            s(28),
            p,
            reinterpret_cast<HMENU>(IDC_EDIT_SHOT_HOTKEY),
            hinstance_,
            this
        );
        mk_btn(p, L"\u6062\u590D\u9ED8\u8BA4", 312, 132, 88, 28, IDC_BTN_SHOT_DEFAULT);
        mk_btn(p, L"\u7ACB\u5373\u622A\u56FE", 412, 132, 88, 28, IDC_BTN_SHOT_NOW);
        lbl_shot_status_ = mk_label(p, L"\u9700\u540C\u65F6\u5305\u542B\u4E24\u4E2A\u4FEE\u9970\u952E\uFF08\u5982 Ctrl+Alt\u3001Ctrl+Shift\uFF09", 40, 172, 540, 34);

        add_card(6, card_x, 250, card_w, 120, L"\u622A\u56FE\u884C\u4E3A");
        mk_label(p, L"\u6309 Enter / \u70B9\u51FB\u5B8C\u6210\u65F6\uFF1A", 40, 270, 175, 22);
        combo_shot_action_ = mk_combo(p, 220, 266, 220, IDC_COMBO_SHOT_ACTION);
        SendMessageW(combo_shot_action_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u590D\u5236\u5230\u526A\u8D34\u677F"));
        SendMessageW(combo_shot_action_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u53E6\u5B58\u4E3A PNG \u6587\u4EF6"));
        chk_shot_highlight_ = mk_check(p, L"\u9F20\u6807\u60AC\u505C\u65F6\u9AD8\u4EAE\u7A97\u53E3\uFF08\u5355\u51FB\u76F4\u63A5\u9009\u4E2D\u6574\u4E2A\u7A97\u53E3\uFF09", 40, 304, 520, IDC_CHK_SHOT_HIGHLIGHT);
        chk_shot_sound_ = mk_check(p, L"\u590D\u5236\u5230\u526A\u8D34\u677F\u65F6\u64AD\u653E\u63D0\u793A\u97F3", 40, 334, 460, IDC_CHK_SHOT_SOUND);

        add_card(6, card_x, 404, card_w, 134, L"\u64CD\u4F5C\u8BF4\u660E");
        mk_label(
            p,
            L"\x2022 \u62D6\u62FD\u9009\u62E9\u533A\u57DF\uFF0C\u6216\u5355\u51FB\u9AD8\u4EAE\u7684\u7A97\u53E3\u76F4\u63A5\u9009\u4E2D\u6574\u4E2A\u7A97\u53E3\n"
            L"\x2022 \u62D6\u62FD\u9009\u533A\u5185\u90E8\u79FB\u52A8\uFF0C\u62D6\u62FD\u8FB9\u7F18 / \u89D2\u70B9\u7F29\u653E\uFF1B\u65B9\u5411\u952E\u5FAE\u8C03 (Shift=10px)\n"
            L"\x2022 \u5DE5\u5177\u680F\uFF1A\u77E9\u5F62 / \u692D\u5706 / \u7BAD\u5934 / \u753B\u7B14 / \u9A6C\u8D5B\u514B / \u6587\u5B57\uFF0C8 \u8272 / 3 \u7C97\u7EC6\uFF0CCtrl+Z \u64A4\u9500\n"
            L"\x2022 Enter \u6216\u53CC\u51FB\u9009\u533A\u5B8C\u6210\uFF1BCtrl+C \u590D\u5236\uFF1BCtrl+S \u53E6\u5B58 PNG\uFF1BEsc \u53D6\u6D88\n"
            L"\x2022 \u5FEB\u6377\u952E\uFF1AV \u9009\u62E9/\u79FB\u52A8\uFF0CR \u77E9\u5F62\uFF0CO \u692D\u5706\uFF0CA \u7BAD\u5934\uFF0CP \u753B\u7B14\uFF0CM \u9A6C\u8D5B\u514B\uFF0CT \u6587\u5B57",
            40, 418, 540, 112
        );
    }

    ApplyFontRecursive(hwnd_, ui_font_);
    for (int i = 0; i < 7; ++i) {
        ApplyFontRecursive(page_panels_[i], ui_font_);
        HWND first = GetWindow(page_panels_[i], GW_CHILD);
        if (first) SendMessageW(first, WM_SETFONT, reinterpret_cast<WPARAM>(title_font_), TRUE);
        EnumChildWindows(
            page_panels_[i],
            [](HWND child, LPARAM lp) -> BOOL {
                const bool dark = (lp != 0);
                wchar_t cls[32]{};
                GetClassNameW(child, cls, 32);
                if (_wcsicmp(cls, L"COMBOBOX") == 0) {
                    EnableDarkUxThemeForProcessAndWindow(child, dark);
                    SetWindowTheme(child, dark ? L"DarkMode_CFD" : L"Explorer", nullptr);
                    SendMessageW(child, WM_THEMECHANGED, 0, 0);
                } else if (_wcsicmp(cls, L"EDIT") == 0 || _wcsicmp(cls, L"LISTBOX") == 0 || _wcsicmp(cls, TRACKBAR_CLASSW) == 0) {
                    EnableDarkUxThemeForProcessAndWindow(child, dark);
                    SetWindowTheme(child, dark ? L"DarkMode_Explorer" : L"Explorer", nullptr);
                    SendMessageW(child, WM_THEMECHANGED, 0, 0);
                } else if (_wcsicmp(cls, L"BUTTON") == 0) {
                    const LONG_PTR style = GetWindowLongPtrW(child, GWL_STYLE);
                    if ((style & BS_TYPEMASK) == BS_AUTOCHECKBOX && dark) {
                        SetWindowTheme(child, L"", L"");
                    }
                }
                return TRUE;
            },
            dark_mode_ ? 1 : 0
        );
    }
    if (list_apps_) SendMessageW(list_apps_, WM_SETFONT, reinterpret_cast<WPARAM>(mono_font_), TRUE);
}

void PreferencesWindow::SwitchTab(PrefTab tab) {
    active_tab_ = tab;
    const int idx = static_cast<int>(tab);
    SendMessageW(nav_list_, LB_SETCURSEL, idx, 0);
    for (int i = 0; i < 7; ++i) {
        ShowWindow(page_panels_[i], i == idx ? SW_SHOW : SW_HIDE);
    }
    if (tab == PrefTab::Appearance) {
        RepaintPreview();
    }
}

void PreferencesWindow::LoadFromManager() {
    if (!manager_) return;
    loading_ui_ = true;
    config_ = manager_->GetConfig();
    phrases_ = manager_->GetCustomPhrases();

    int shift_idx = 0;
    if (config_.shift_toggle_action == "commit_candidate") shift_idx = 1;
    else if (config_.shift_toggle_action == "discard_preedit") shift_idx = 2;
    SendMessageW(combo_shift_, CB_SETCURSEL, shift_idx, 0);

    SendMessageW(combo_page_size_, CB_SETCURSEL, std::clamp(config_.page_size, 5, 9) - 5, 0);
    SendMessageW(chk_hud_, BM_SETCHECK, config_.show_hud_badge ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_statusbar_, BM_SETCHECK, config_.show_status_bar ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_autostart_, BM_SETCHECK, QueryAutoStartRegistry() ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_autoupdate_, BM_SETCHECK, config_.auto_check_updates ? BST_CHECKED : BST_UNCHECKED, 0);

    SendMessageW(list_apps_, LB_RESETCONTENT, 0, 0);
    for (const auto& app : config_.ascii_default_apps) {
        const std::wstring w = Utf8ToWide(app);
        SendMessageW(list_apps_, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(w.c_str()));
    }

    int schema_idx = 0;
    if (config_.pinyin_schema == "xiaohe") schema_idx = 1;
    else if (config_.pinyin_schema == "ziranma") schema_idx = 2;
    else if (config_.pinyin_schema == "sogou") schema_idx = 3;
    else if (config_.pinyin_schema == "microsoft") schema_idx = 4;
    else if (config_.pinyin_schema == "zhineng_abc") schema_idx = 5;
    SendMessageW(combo_schema_, CB_SETCURSEL, schema_idx, 0);
    for (int i = 0; i < 12; ++i) {
        const bool on = (config_.fuzzy_flags & (1u << i)) != 0;
        SendMessageW(chk_fuzzy_[i], BM_SETCHECK, on ? BST_CHECKED : BST_UNCHECKED, 0);
    }

    SendMessageW(chk_smart_punct_, BM_SETCHECK, config_.smart_numeric_punct ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_abbrev_, BM_SETCHECK, config_.enable_abbrev_pinyin ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_typo_, BM_SETCHECK, config_.enable_typo_correction ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_vmode_, BM_SETCHECK, config_.enable_v_mode ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_macros_, BM_SETCHECK, config_.enable_macros ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_camel_, BM_SETCHECK, config_.auto_english_camelcase ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_english_, BM_SETCHECK, config_.enable_english_candidates ? BST_CHECKED : BST_UNCHECKED, 0);

    SendMessageW(list_phrases_, LB_RESETCONTENT, 0, 0);
    for (const auto& cp : phrases_) {
        const std::wstring line = Utf8ToWide(cp.code + "\t" + cp.text);
        SendMessageW(list_phrases_, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(line.c_str()));
    }

    SendMessageW(combo_orient_, CB_SETCURSEL, config_.candidate_orientation == CandidateOrientationPref::Vertical ? 1 : 0, 0);
    SendMessageW(combo_theme_, CB_SETCURSEL, static_cast<int>(config_.candidate_theme), 0);
    const int fsz = std::clamp(static_cast<int>(config_.candidate_font_size + 0.5), 12, 22);
    SendMessageW(slider_font_, TBM_SETPOS, TRUE, fsz);
    const std::wstring fsz_txt = std::to_wstring(fsz) + L" pt";
    SetWindowTextW(lbl_font_val_, fsz_txt.c_str());
    SendMessageW(combo_arrow_, CB_SETCURSEL, config_.arrow_keys_mode == "preedit_caret" ? 1 : 0, 0);

    SendMessageW(chk_shot_enabled_, BM_SETCHECK, config_.screenshot_enabled ? BST_CHECKED : BST_UNCHECKED, 0);
    const std::wstring hk_w = Utf8ToWide(FormatScreenshotHotkey(ScreenshotHotkeySpec{config_.screenshot_vk, config_.screenshot_modifiers}));
    SetWindowTextW(edit_shot_hotkey_, hk_w.c_str());
    InvalidateRect(edit_shot_hotkey_, nullptr, FALSE);
    SendMessageW(combo_shot_action_, CB_SETCURSEL, config_.screenshot_action == "save_to_file" ? 1 : 0, 0);
    SendMessageW(chk_shot_highlight_, BM_SETCHECK, config_.screenshot_highlight_windows ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_shot_sound_, BM_SETCHECK, config_.screenshot_play_sound ? BST_CHECKED : BST_UNCHECKED, 0);

    loading_ui_ = false;
    RefreshStatsAndStatus();
    RepaintPreview();
}

void PreferencesWindow::SaveToManager() {
    if (loading_ui_ || !manager_) return;

    const LRESULT shift_sel = SendMessageW(combo_shift_, CB_GETCURSEL, 0, 0);
    if (shift_sel == 1) config_.shift_toggle_action = "commit_candidate";
    else if (shift_sel == 2) config_.shift_toggle_action = "discard_preedit";
    else config_.shift_toggle_action = "commit_raw_ascii";

    const LRESULT ps_sel = SendMessageW(combo_page_size_, CB_GETCURSEL, 0, 0);
    if (ps_sel >= 0 && ps_sel <= 4) config_.page_size = static_cast<int32_t>(5 + ps_sel);

    config_.show_hud_badge = SendMessageW(chk_hud_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.show_status_bar = SendMessageW(chk_statusbar_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.auto_start_broker = SendMessageW(chk_autostart_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.auto_check_updates = SendMessageW(chk_autoupdate_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    SyncAutoStartRegistry(config_.auto_start_broker);

    const char* schemas[] = {"full_pinyin", "xiaohe", "ziranma", "sogou", "microsoft", "zhineng_abc"};
    const LRESULT sc_sel = SendMessageW(combo_schema_, CB_GETCURSEL, 0, 0);
    if (sc_sel >= 0 && sc_sel < 6) config_.pinyin_schema = schemas[sc_sel];

    uint32_t fuzzy = 0;
    for (int i = 0; i < 12; ++i) {
        if (SendMessageW(chk_fuzzy_[i], BM_GETCHECK, 0, 0) == BST_CHECKED) fuzzy |= (1u << i);
    }
    config_.fuzzy_flags = fuzzy;

    config_.smart_numeric_punct = SendMessageW(chk_smart_punct_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.enable_abbrev_pinyin = SendMessageW(chk_abbrev_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.enable_typo_correction = SendMessageW(chk_typo_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.enable_v_mode = SendMessageW(chk_vmode_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.enable_macros = SendMessageW(chk_macros_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.auto_english_camelcase = SendMessageW(chk_camel_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.enable_english_candidates = SendMessageW(chk_english_, BM_GETCHECK, 0, 0) == BST_CHECKED;

    config_.candidate_orientation = (SendMessageW(combo_orient_, CB_GETCURSEL, 0, 0) == 1)
        ? CandidateOrientationPref::Vertical
        : CandidateOrientationPref::Horizontal;
    const LRESULT th_sel = SendMessageW(combo_theme_, CB_GETCURSEL, 0, 0);
    if (th_sel >= 0 && th_sel <= 3) config_.candidate_theme = static_cast<CandidateThemePref>(th_sel);
    const LRESULT fsz = SendMessageW(slider_font_, TBM_GETPOS, 0, 0);
    config_.candidate_font_size = static_cast<double>(std::clamp<int>(static_cast<int>(fsz), 12, 22));
    config_.arrow_keys_mode = (SendMessageW(combo_arrow_, CB_GETCURSEL, 0, 0) == 1) ? "preedit_caret" : "candidate_highlight";

    config_.screenshot_enabled = SendMessageW(chk_shot_enabled_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.screenshot_action = (SendMessageW(combo_shot_action_, CB_GETCURSEL, 0, 0) == 1) ? "save_to_file" : "copy_to_clipboard";
    config_.screenshot_highlight_windows = SendMessageW(chk_shot_highlight_, BM_GETCHECK, 0, 0) == BST_CHECKED;
    config_.screenshot_play_sound = SendMessageW(chk_shot_sound_, BM_GETCHECK, 0, 0) == BST_CHECKED;

    manager_->UpdateConfigAndSync(config_);
    if (callbacks_.on_config_changed) {
        callbacks_.on_config_changed(config_);
    }
    RefreshStatsAndStatus();
    RepaintPreview();
}

void PreferencesWindow::RefreshStatsAndStatus() {
    if (!hwnd_ || !manager_) return;
    const DictionaryStatsDto st = manager_->GetStats();
    std::wostringstream s0, s1, s2, s3, s4;
    s0 << L"\u7CFB\u7EDF\u8BCD\u5E93\u8BCD\u6761\u6570\uFF1A" << st.system_entries;
    s1 << L"\u7CFB\u7EDF Bigram \u642D\u914D\uFF1A" << st.system_bigrams;
    s2 << L"\u7528\u6237\u81EA\u5B66\u4E60\u8BCD\u6761\uFF1A" << st.user_words << L"\uFF08\u7D2F\u8BA1\u4E0A\u5C4F " << st.user_commits << L" \u6B21\uFF09";
    s3 << L"\u7528\u6237\u4E0A\u4E0B\u6587 Bigram\uFF1A" << st.user_bigrams;
    s4 << L"\u81EA\u5B9A\u4E49\u77ED\u8BED\u6570\uFF1A" << st.custom_phrases;
    SetWindowTextW(lbl_stats_[0], s0.str().c_str());
    SetWindowTextW(lbl_stats_[1], s1.str().c_str());
    SetWindowTextW(lbl_stats_[2], s2.str().c_str());
    SetWindowTextW(lbl_stats_[3], s3.str().c_str());
    SetWindowTextW(lbl_stats_[4], s4.str().c_str());

    if (!lexicon_status_.empty()) {
        SetWindowTextW(lbl_lex_status_, Utf8ToWide(lexicon_status_).c_str());
    }

    if (callbacks_.query_screenshot_status) {
        const ScreenshotStatusInfo info = callbacks_.query_screenshot_status();
        std::string msg;
        shot_has_warning_ = !info.warning.empty();
        if (!info.warning.empty()) {
            msg = "\xE2\x9A\xA0 " + info.warning;
        } else if (!info.effective_hotkey.empty()) {
            msg = "\xE5\xBD\x93\xE5\x89\x8D\xE7\x94\x9F\xE6\x95\x88\xEF\xBC\x9A" + info.effective_hotkey +
                  "\xEF\xBC\x88\xE5\x9C\xA8\xE4\xBB\xBB\xE6\x84\x8F\xE5\xBA\x94\xE7\x94\xA8\xE4\xB8\xAD\xE6\x8C\x89\xE4\xB8\x8B\xE5\x8D\xB3\xE5\x8F\xAF\xE6\x88\xAA\xE5\x9B\xBE\xEF\xBC\x89";
        } else {
            msg = "\xE9\x9C\x80\xE5\x90\x8C\xE6\x97\xB6\xE5\x8C\x85\xE5\x90\xAB\xE4\xB8\xA4\xE4\xB8\xAA\xE4\xBF\xAE\xE9\xA5\xB0\xE9\x94\xAE\xEF\xBC\x88\xE5\xA6\x82 "
                  "Ctrl+Alt\xE3\x80\x81" "Ctrl+Shift\xEF\xBC\x89";
        }
        SetWindowTextW(lbl_shot_status_, Utf8ToWide(msg).c_str());
    }

    if (callbacks_.query_update_state) {
        RefreshUpdateUi(callbacks_.query_update_state());
    }
}

void PreferencesWindow::RefreshUpdateUi(const UpdateStateSnapshot& snap) {
    if (!hwnd_) return;
    if (lbl_update_status_) {
        SetWindowTextW(lbl_update_status_, Utf8ToWide(FormatUpdatePreferencesText(snap)).c_str());
    }
    if (btn_update_action_) {
        SetWindowTextW(btn_update_action_, Utf8ToWide(FormatUpdateButtonLabel(snap)).c_str());
        const bool busy = (snap.stage == UpdateStage::Checking || snap.stage == UpdateStage::Downloading || snap.stage == UpdateStage::Applying);
        EnableWindow(btn_update_action_, busy ? FALSE : TRUE);
    }
}

void PreferencesWindow::SyncAutoStartRegistry(bool enabled) {
    HKEY hKey = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kRunRegKey, 0, KEY_WRITE, &hKey) != ERROR_SUCCESS) {
        return;
    }
    if (enabled) {
        wchar_t exe_path[MAX_PATH * 2]{};
        const DWORD len = GetModuleFileNameW(nullptr, exe_path, static_cast<DWORD>(sizeof(exe_path) / sizeof(exe_path[0])));
        if (len > 0) {
            const std::wstring val = L"\"" + std::wstring(exe_path, len) + L"\" --daemon";
            RegSetValueExW(hKey, kRunRegValue, 0, REG_SZ, reinterpret_cast<const BYTE*>(val.c_str()), static_cast<DWORD>((val.size() + 1) * sizeof(wchar_t)));
        }
    } else {
        RegDeleteValueW(hKey, kRunRegValue);
    }
    RegCloseKey(hKey);
}

bool PreferencesWindow::QueryAutoStartRegistry() const {
    HKEY hKey = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kRunRegKey, 0, KEY_READ, &hKey) != ERROR_SUCCESS) {
        return config_.auto_start_broker;
    }
    const LONG rc = RegQueryValueExW(hKey, kRunRegValue, nullptr, nullptr, nullptr, nullptr);
    RegCloseKey(hKey);
    return rc == ERROR_SUCCESS;
}

void PreferencesWindow::ImportLexiconFromPathDialog() {
    if (!manager_) return;
    wchar_t file_buf[MAX_PATH * 2]{};
    OPENFILENAMEW ofn{};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = hwnd_;
    ofn.lpstrFilter = L"\u8BCD\u5E93\u6587\u4EF6 (*.scel;*.yaml;*.tsv;*.txt)\0*.scel;*.yaml;*.tsv;*.txt\0\u6240\u6709\u6587\u4EF6 (*.*)\0*.*\0";
    ofn.lpstrFile = file_buf;
    ofn.nMaxFile = static_cast<DWORD>(sizeof(file_buf) / sizeof(file_buf[0]));
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST;
    if (!GetOpenFileNameW(&ofn)) return;

    const std::string path_utf8 = WideToUtf8(file_buf);
    FILETIME ft{};
    GetSystemTimeAsFileTime(&ft);
    ULARGE_INTEGER uli{};
    uli.LowPart = ft.dwLowDateTime;
    uli.HighPart = ft.dwHighDateTime;
    const uint64_t now_ms = (uli.QuadPart > 116444736000000000ULL) ? ((uli.QuadPart - 116444736000000000ULL) / 10000ULL) : 0;

    const std::string reply_json = manager_->ImportLexiconFile(path_utf8, now_ms);
    lexicon_status_ = FormatFriendlyImportStatus(reply_json);
    RefreshStatsAndStatus();
}

void PreferencesWindow::ExportUserTsvDialog() {
    if (!manager_) return;
    const std::string tsv = manager_->ExportUserTsv();
    wchar_t file_buf[MAX_PATH * 2] = L"zhuo_user_lexicon.tsv";
    OPENFILENAMEW ofn{};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = hwnd_;
    ofn.lpstrFilter = L"TSV \u6587\u4EF6 (*.tsv)\0*.tsv\0\u6240\u6709\u6587\u4EF6 (*.*)\0*.*\0";
    ofn.lpstrFile = file_buf;
    ofn.nMaxFile = static_cast<DWORD>(sizeof(file_buf) / sizeof(file_buf[0]));
    ofn.lpstrDefExt = L"tsv";
    ofn.Flags = OFN_OVERWRITEPROMPT;
    if (!GetSaveFileNameW(&ofn)) return;

    const std::string full_utf8 = WideToUtf8(file_buf);
    std::ofstream out(full_utf8, std::ios::binary | std::ios::trunc);
    if (out) {
        out.write(tsv.data(), static_cast<std::streamsize>(tsv.size()));
        const size_t slash = full_utf8.find_last_of("\\/");
        const std::string fname = (slash == std::string::npos) ? full_utf8 : full_utf8.substr(slash + 1);
        lexicon_status_ = "\xE5\xB7\xB2\xE5\xAF\xBC\xE5\x87\xBA\xE8\x87\xB3 " + fname;
    } else {
        lexicon_status_ = "\xE5\xAF\xBC\xE5\x87\xBA\xE5\xA4\xB1\xE8\xB4\xA5";
    }
    RefreshStatsAndStatus();
}

void PreferencesWindow::RepaintPreview() {
    if (preview_hwnd_) {
        InvalidateRect(preview_hwnd_, nullptr, FALSE);
    }
}

void PreferencesWindow::AddAsciiDefaultApp() {
    std::string app = WideToUtf8(GetWindowTextStr(edit_app_));
    while (!app.empty() && (app.back() == ' ' || app.back() == '\t')) app.pop_back();
    size_t lead = 0;
    while (lead < app.size() && (app[lead] == ' ' || app[lead] == '\t')) ++lead;
    app = app.substr(lead);
    if (!app.empty() && std::find(config_.ascii_default_apps.begin(), config_.ascii_default_apps.end(), app) == config_.ascii_default_apps.end()) {
        config_.ascii_default_apps.push_back(app);
        SetWindowTextW(edit_app_, L"");
        SendMessageW(list_apps_, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(Utf8ToWide(app).c_str()));
        SaveToManager();
    }
}

void PreferencesWindow::AddCustomPhrase() {
    if (!manager_) return;
    const std::string c = WideToUtf8(GetWindowTextStr(edit_phrase_code_));
    const std::string t = WideToUtf8(GetWindowTextStr(edit_phrase_text_));
    if (!c.empty() && !t.empty()) {
        phrases_.push_back(CustomPhraseItem{c, t, 1});
        manager_->SaveAndReloadCustomPhrases(phrases_);
        SetWindowTextW(edit_phrase_code_, L"");
        SetWindowTextW(edit_phrase_text_, L"");
        LoadFromManager();
    }
}

void PreferencesWindow::PaintSidebarItem(const DRAWITEMSTRUCT* dis) {
    if (!dis || dis->itemID == static_cast<UINT>(-1)) return;
    const int idx = static_cast<int>(dis->itemID);
    const bool selected = (dis->itemState & ODS_SELECTED) != 0;
    const bool hovered = (idx == nav_hover_idx_) && !selected;

    const COLORREF sb_bg = dark_mode_ ? RGB(30, 32, 40) : RGB(243, 244, 247);
    const COLORREF pill_bg = selected
        ? (dark_mode_ ? RGB(46, 51, 68) : RGB(223, 227, 236))
        : (hovered ? (dark_mode_ ? RGB(39, 43, 55) : RGB(234, 236, 241)) : sb_bg);
    const COLORREF txt_col = selected
        ? (dark_mode_ ? RGB(255, 255, 255) : RGB(18, 22, 30))
        : (dark_mode_ ? RGB(180, 187, 202) : RGB(64, 70, 82));
    const COLORREF ico_col = selected
        ? (dark_mode_ ? RGB(96, 165, 250) : RGB(0, 103, 192))
        : txt_col;

    HDC hdc = dis->hDC;
    HBRUSH bgb = CreateSolidBrush(sb_bg);
    FillRect(hdc, &dis->rcItem, bgb);
    DeleteObject(bgb);

    if (selected || hovered) {
        RECT pill = dis->rcItem;
        pill.left += ScalePx(10, dpi_scale_);
        pill.right -= ScalePx(10, dpi_scale_);
        pill.top += ScalePx(2, dpi_scale_);
        pill.bottom -= ScalePx(2, dpi_scale_);
        DrawRoundedRectGdi(hdc, pill, ScalePx(7, dpi_scale_), pill_bg, pill_bg);
    }

    if (selected) {
        RECT bar = dis->rcItem;
        bar.left += ScalePx(11, dpi_scale_);
        bar.right = bar.left + ScalePx(3, dpi_scale_);
        bar.top += ScalePx(9, dpi_scale_);
        bar.bottom -= ScalePx(9, dpi_scale_);
        DrawRoundedRectGdi(hdc, bar, 2, ico_col, ico_col);
    }

    const int cy = (dis->rcItem.top + dis->rcItem.bottom) / 2;
    const int icon_cx = dis->rcItem.left + ScalePx(28, dpi_scale_);
    DrawSidebarVectorIcon(hdc, idx, icon_cx, cy, ico_col);

    const int len = static_cast<int>(SendMessageW(dis->hwndItem, LB_GETTEXTLEN, dis->itemID, 0));
    if (len > 0) {
        std::wstring text(static_cast<size_t>(len) + 1, L'\0');
        SendMessageW(dis->hwndItem, LB_GETTEXT, dis->itemID, reinterpret_cast<LPARAM>(text.data()));
        text.resize(static_cast<size_t>(len));

        SetBkMode(hdc, TRANSPARENT);
        SetTextColor(hdc, txt_col);
        HGDIOBJ old_font = SelectObject(hdc, selected ? small_font_ : ui_font_);
        RECT tr = dis->rcItem;
        tr.left += ScalePx(44, dpi_scale_);
        tr.right -= ScalePx(10, dpi_scale_);
        DrawTextW(hdc, text.c_str(), static_cast<int>(text.size()), &tr, DT_LEFT | DT_VCENTER | DT_SINGLELINE);
        SelectObject(hdc, old_font);
    }
}

void PreferencesWindow::PaintOwnerListItem(const DRAWITEMSTRUCT* dis, bool is_phrases) {
    if (!dis || dis->itemID == static_cast<UINT>(-1)) return;
    const bool selected = (dis->itemState & ODS_SELECTED) != 0;

    const COLORREF bg = selected
        ? (dark_mode_ ? RGB(42, 76, 130) : RGB(224, 238, 255))
        : (dark_mode_ ? RGB(42, 46, 58) : RGB(255, 255, 255));
    const COLORREF fg = selected
        ? (dark_mode_ ? RGB(255, 255, 255) : RGB(15, 45, 90))
        : (dark_mode_ ? RGB(230, 234, 244) : RGB(26, 29, 36));
    const COLORREF pill = dark_mode_ ? RGB(58, 64, 80) : RGB(236, 240, 247);

    HDC hdc = dis->hDC;
    HBRUSH bgb = CreateSolidBrush(bg);
    FillRect(hdc, &dis->rcItem, bgb);
    DeleteObject(bgb);

    const int len = static_cast<int>(SendMessageW(dis->hwndItem, LB_GETTEXTLEN, dis->itemID, 0));
    if (len <= 0) return;
    std::wstring text(static_cast<size_t>(len) + 1, L'\0');
    SendMessageW(dis->hwndItem, LB_GETTEXT, dis->itemID, reinterpret_cast<LPARAM>(text.data()));
    text.resize(static_cast<size_t>(len));

    SetBkMode(hdc, TRANSPARENT);
    SetTextColor(hdc, fg);

    if (is_phrases) {
        const size_t tab = text.find(L'\t');
        const std::wstring code = (tab == std::wstring::npos) ? text : text.substr(0, tab);
        const std::wstring body = (tab == std::wstring::npos) ? L"" : text.substr(tab + 1);

        RECT pr = dis->rcItem;
        pr.left += ScalePx(6, dpi_scale_);
        pr.right = pr.left + ScalePx(86, dpi_scale_);
        pr.top += ScalePx(4, dpi_scale_);
        pr.bottom -= ScalePx(4, dpi_scale_);
        DrawRoundedRectGdi(hdc, pr, ScalePx(4, dpi_scale_), pill, pill);

        HGDIOBJ old_font = SelectObject(hdc, mono_font_);
        DrawTextW(hdc, code.c_str(), static_cast<int>(code.size()), &pr, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
        SelectObject(hdc, ui_font_);
        RECT br = dis->rcItem;
        br.left = pr.right + ScalePx(12, dpi_scale_);
        br.right -= ScalePx(8, dpi_scale_);
        DrawTextW(hdc, body.c_str(), static_cast<int>(body.size()), &br, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
        SelectObject(hdc, old_font);
    } else {
        HGDIOBJ old_font = SelectObject(hdc, mono_font_);
        RECT tr = dis->rcItem;
        tr.left += ScalePx(10, dpi_scale_);
        tr.right -= ScalePx(8, dpi_scale_);
        DrawTextW(hdc, text.c_str(), static_cast<int>(text.size()), &tr, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
        SelectObject(hdc, old_font);
    }
}

void PreferencesWindow::PaintOwnerButton(const DRAWITEMSTRUCT* dis) {
    if (!dis) return;
    const bool pressed = (dis->itemState & ODS_SELECTED) != 0;
    const bool disabled = (dis->itemState & ODS_DISABLED) != 0;
    const bool is_destructive = (dis->CtlID == IDC_BTN_RESET_LEX);
    const bool is_primary = (dis->CtlID == IDC_BTN_SHOT_NOW);

    COLORREF bg = dark_mode_ ? RGB(49, 54, 68) : RGB(236, 239, 245);
    COLORREF border = dark_mode_ ? RGB(74, 80, 98) : RGB(208, 214, 226);
    COLORREF fg = dark_mode_ ? RGB(236, 240, 248) : RGB(26, 29, 36);

    if (is_primary) {
        bg = dark_mode_ ? RGB(37, 99, 235) : RGB(0, 103, 192);
        border = bg;
        fg = RGB(255, 255, 255);
    } else if (is_destructive) {
        fg = dark_mode_ ? RGB(248, 113, 113) : RGB(196, 43, 43);
        border = dark_mode_ ? RGB(127, 54, 58) : RGB(228, 180, 180);
    }

    if (pressed) {
        bg = is_primary
            ? (dark_mode_ ? RGB(29, 78, 216) : RGB(0, 84, 160))
            : (dark_mode_ ? RGB(60, 66, 84) : RGB(218, 223, 234));
    }
    if (disabled) {
        fg = dark_mode_ ? RGB(120, 126, 140) : RGB(150, 156, 168);
    }

    HDC hdc = dis->hDC;
    HBRUSH parent_br = card_brush_ ? card_brush_ : canvas_brush_;
    FillRect(hdc, &dis->rcItem, parent_br);

    RECT rr = dis->rcItem;
    DrawRoundedRectGdi(hdc, rr, ScalePx(6, dpi_scale_), bg, border);

    const std::wstring text = GetWindowTextStr(dis->hwndItem);
    if (!text.empty()) {
        SetBkMode(hdc, TRANSPARENT);
        SetTextColor(hdc, fg);
        HGDIOBJ old_font = SelectObject(hdc, ui_font_);
        DrawTextW(hdc, text.c_str(), static_cast<int>(text.size()), &rr, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        SelectObject(hdc, old_font);
    }
}

void PreferencesWindow::PaintCardPage(HWND page_hwnd, int tab_idx) {
    PAINTSTRUCT ps{};
    HDC hdc = BeginPaint(page_hwnd, &ps);
    RECT cr{};
    GetClientRect(page_hwnd, &cr);
    FillRect(hdc, &cr, canvas_brush_);

    if (tab_idx >= 0 && tab_idx < 7) {
        const COLORREF card_fill = dark_mode_ ? RGB(34, 37, 47) : RGB(247, 248, 250);
        const COLORREF card_border = dark_mode_ ? RGB(52, 56, 70) : RGB(230, 233, 240);
        const COLORREF hdr_color = dark_mode_ ? RGB(158, 166, 184) : RGB(86, 94, 108);

        SetBkMode(hdc, TRANSPARENT);
        SetTextColor(hdc, hdr_color);
        HGDIOBJ old_font = SelectObject(hdc, small_font_);

        for (const auto& card : page_cards_[tab_idx]) {
            const int x = ScalePx(card.x, dpi_scale_);
            const int y = ScalePx(card.y, dpi_scale_);
            const int w = ScalePx(card.w, dpi_scale_);
            const int h = ScalePx(card.h, dpi_scale_);
            if (!card.title.empty()) {
                RECT tr{x + ScalePx(4, dpi_scale_), y - ScalePx(22, dpi_scale_), x + w, y - ScalePx(3, dpi_scale_)};
                DrawTextW(hdc, card.title.c_str(), static_cast<int>(card.title.size()), &tr, DT_LEFT | DT_VCENTER | DT_SINGLELINE);
            }
            RECT rc{x, y, x + w, y + h};
            DrawRoundedRectGdi(hdc, rc, ScalePx(10, dpi_scale_), card_fill, card_border);
        }
        SelectObject(hdc, old_font);
    }

    EndPaint(page_hwnd, &ps);
}

void PreferencesWindow::PaintHotkeyRecorder(HWND hwnd) {
    PAINTSTRUCT ps{};
    HDC hdc = BeginPaint(hwnd, &ps);
    RECT rc{};
    GetClientRect(hwnd, &rc);

    const COLORREF accent = dark_mode_ ? RGB(59, 130, 246) : RGB(0, 103, 192);
    const COLORREF bg = recording_hotkey_
        ? (dark_mode_ ? RGB(30, 48, 78) : RGB(232, 243, 255))
        : (dark_mode_ ? RGB(42, 46, 58) : RGB(255, 255, 255));
    const COLORREF border = recording_hotkey_
        ? accent
        : (dark_mode_ ? RGB(68, 74, 92) : RGB(205, 210, 222));
    const COLORREF fg = recording_hotkey_
        ? accent
        : (dark_mode_ ? RGB(236, 240, 248) : RGB(26, 29, 36));

    HBRUSH parent_br = card_brush_ ? card_brush_ : canvas_brush_;
    FillRect(hdc, &rc, parent_br);

    RECT pill = rc;
    DrawRoundedRectGdi(hdc, pill, ScalePx(6, dpi_scale_), bg, border);
    if (recording_hotkey_) {
        InflateRect(&pill, -1, -1);
        HGDIOBJ old_br = SelectObject(hdc, GetStockObject(NULL_BRUSH));
        HPEN ap = CreatePen(PS_SOLID, 1, accent);
        HGDIOBJ old_p = SelectObject(hdc, ap);
        RoundRect(hdc, pill.left, pill.top, pill.right, pill.bottom, ScalePx(5, dpi_scale_) * 2, ScalePx(5, dpi_scale_) * 2);
        SelectObject(hdc, old_p);
        SelectObject(hdc, old_br);
        DeleteObject(ap);
    }

    std::wstring label;
    if (recording_hotkey_) {
        label = hotkey_live_hint_.empty() ? L"\u8BF7\u6309\u4E0B\u5FEB\u6377\u952E..." : hotkey_live_hint_;
    } else {
        label = Utf8ToWide(FormatScreenshotHotkey(ScreenshotHotkeySpec{config_.screenshot_vk, config_.screenshot_modifiers}));
    }

    SetBkMode(hdc, TRANSPARENT);
    SetTextColor(hdc, fg);
    HGDIOBJ old_font = SelectObject(hdc, small_font_);
    DrawTextW(hdc, label.c_str(), static_cast<int>(label.size()), &rc, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    SelectObject(hdc, old_font);

    EndPaint(hwnd, &ps);
}

LRESULT CALLBACK PreferencesWindow::PageWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<PreferencesWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) {
        if (msg == WM_PAINT) {
            const int tab_idx = static_cast<int>(reinterpret_cast<INT_PTR>(GetMenu(hwnd)));
            self->PaintCardPage(hwnd, tab_idx);
            return 0;
        }
        if (msg == WM_CTLCOLORSTATIC || msg == WM_CTLCOLORBTN) {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            HWND child = reinterpret_cast<HWND>(lParam);
            const HWND first_title = GetWindow(hwnd, GW_CHILD);
            const bool is_title = (child == first_title);
            const bool is_shot_warn = (child == self->lbl_shot_status_ && self->shot_has_warning_);
            SetBkMode(hdc, TRANSPARENT);
            if (is_shot_warn) {
                SetTextColor(hdc, self->dark_mode_ ? RGB(251, 146, 60) : RGB(202, 80, 16));
            } else {
                SetTextColor(hdc, self->dark_mode_ ? RGB(232, 236, 245) : RGB(28, 32, 40));
            }
            return reinterpret_cast<LRESULT>(is_title ? self->canvas_brush_ : self->card_brush_);
        }
        if (msg == WM_CTLCOLOREDIT) {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            SetBkColor(hdc, self->dark_mode_ ? RGB(42, 46, 58) : RGB(255, 255, 255));
            SetTextColor(hdc, self->dark_mode_ ? RGB(235, 239, 248) : RGB(24, 28, 36));
            return reinterpret_cast<LRESULT>(self->input_brush_);
        }
        if (msg == WM_CTLCOLORLISTBOX) {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            SetBkColor(hdc, self->dark_mode_ ? RGB(42, 46, 58) : RGB(255, 255, 255));
            SetTextColor(hdc, self->dark_mode_ ? RGB(235, 239, 248) : RGB(24, 28, 36));
            return reinterpret_cast<LRESULT>(self->input_brush_);
        }
        if (msg == WM_DRAWITEM) {
            const auto* dis = reinterpret_cast<const DRAWITEMSTRUCT*>(lParam);
            if (dis && dis->CtlID == IDC_LIST_PHRASES) {
                self->PaintOwnerListItem(dis, true);
                return TRUE;
            }
            if (dis && dis->CtlID == IDC_LIST_APPS) {
                self->PaintOwnerListItem(dis, false);
                return TRUE;
            }
            if (dis && dis->CtlType == ODT_BUTTON) {
                self->PaintOwnerButton(dis);
                return TRUE;
            }
        }
        if (msg == WM_COMMAND || msg == WM_HSCROLL || msg == WM_NOTIFY) {
            return SendMessageW(GetParent(hwnd), msg, wParam, lParam);
        }
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CALLBACK PreferencesWindow::HotkeyRecorderProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<PreferencesWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) {
        if (msg == WM_PAINT) {
            self->PaintHotkeyRecorder(hwnd);
            return 0;
        }
        if (msg == WM_LBUTTONDOWN) {
            SetFocus(hwnd);
            self->recording_hotkey_ = true;
            self->hotkey_live_hint_.clear();
            InvalidateRect(hwnd, nullptr, FALSE);
            return 0;
        }
        if (msg == WM_SETFOCUS) {
            self->recording_hotkey_ = true;
            self->hotkey_live_hint_.clear();
            InvalidateRect(hwnd, nullptr, FALSE);
            return 0;
        }
        if (msg == WM_KILLFOCUS) {
            self->recording_hotkey_ = false;
            self->hotkey_live_hint_.clear();
            InvalidateRect(hwnd, nullptr, FALSE);
            return 0;
        }
        if (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) {
            if (!self->recording_hotkey_) return 0;
            const uint32_t vk = static_cast<uint32_t>(wParam);
            if (vk == VK_ESCAPE) {
                self->recording_hotkey_ = false;
                self->hotkey_live_hint_.clear();
                SetFocus(self->hwnd_);
                InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
            }
            uint32_t mods = 0;
            if (GetKeyState(VK_CONTROL) & 0x8000) mods |= ZHUO_HOTKEY_MOD_CONTROL;
            if (GetKeyState(VK_MENU) & 0x8000) mods |= ZHUO_HOTKEY_MOD_ALT;
            if (GetKeyState(VK_SHIFT) & 0x8000) mods |= ZHUO_HOTKEY_MOD_SHIFT;
            if ((GetKeyState(VK_LWIN) & 0x8000) || (GetKeyState(VK_RWIN) & 0x8000)) mods |= ZHUO_HOTKEY_MOD_WIN;

            const bool is_mod_only = (vk == VK_CONTROL || vk == VK_LCONTROL || vk == VK_RCONTROL ||
                vk == VK_MENU || vk == VK_LMENU || vk == VK_RMENU ||
                vk == VK_SHIFT || vk == VK_LSHIFT || vk == VK_RSHIFT ||
                vk == VK_LWIN || vk == VK_RWIN);
            if (is_mod_only) {
                std::wstring hint;
                if (mods & ZHUO_HOTKEY_MOD_CONTROL) hint += L"Ctrl+";
                if (mods & ZHUO_HOTKEY_MOD_ALT) hint += L"Alt+";
                if (mods & ZHUO_HOTKEY_MOD_SHIFT) hint += L"Shift+";
                if (mods & ZHUO_HOTKEY_MOD_WIN) hint += L"Win+";
                hint += L"...";
                self->hotkey_live_hint_ = hint;
                InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
            }

            ScreenshotHotkeySpec spec{vk, mods};
            std::string err;
            if (ValidateScreenshotHotkey(spec, &err)) {
                self->config_.screenshot_vk = spec.vk;
                self->config_.screenshot_modifiers = spec.modifiers;
                self->recording_hotkey_ = false;
                self->hotkey_live_hint_.clear();
                self->SaveToManager();
                SetFocus(self->hwnd_);
                InvalidateRect(hwnd, nullptr, FALSE);
            } else {
                MessageBeep(MB_ICONWARNING);
                self->shot_has_warning_ = true;
                SetWindowTextW(self->lbl_shot_status_, Utf8ToWide("\xE2\x9A\xA0 " + err).c_str());
            }
            return 0;
        }
        if (msg == WM_KEYUP || msg == WM_SYSKEYUP) {
            if (self->recording_hotkey_) {
                uint32_t mods = 0;
                if (GetKeyState(VK_CONTROL) & 0x8000) mods |= ZHUO_HOTKEY_MOD_CONTROL;
                if (GetKeyState(VK_MENU) & 0x8000) mods |= ZHUO_HOTKEY_MOD_ALT;
                if (GetKeyState(VK_SHIFT) & 0x8000) mods |= ZHUO_HOTKEY_MOD_SHIFT;
                if ((GetKeyState(VK_LWIN) & 0x8000) || (GetKeyState(VK_RWIN) & 0x8000)) mods |= ZHUO_HOTKEY_MOD_WIN;
                std::wstring hint;
                if (mods & ZHUO_HOTKEY_MOD_CONTROL) hint += L"Ctrl+";
                if (mods & ZHUO_HOTKEY_MOD_ALT) hint += L"Alt+";
                if (mods & ZHUO_HOTKEY_MOD_SHIFT) hint += L"Shift+";
                if (mods & ZHUO_HOTKEY_MOD_WIN) hint += L"Win+";
                if (!hint.empty()) hint += L"...";
                self->hotkey_live_hint_ = hint;
                InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
            }
        }
        if (msg == WM_CHAR || msg == WM_SYSCHAR) {
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CALLBACK PreferencesWindow::PreviewWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<PreferencesWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self && msg == WM_PAINT) {
        PAINTSTRUCT ps{};
        BeginPaint(hwnd, &ps);
        RECT rc{};
        GetClientRect(hwnd, &rc);
        if (self->d2d_factory_ && self->dwrite_factory_) {
            if (!self->preview_rt_) {
                D2D1_SIZE_U sz = D2D1::SizeU(static_cast<UINT32>(rc.right), static_cast<UINT32>(rc.bottom));
                self->d2d_factory_->CreateHwndRenderTarget(
                    D2D1::RenderTargetProperties(),
                    D2D1::HwndRenderTargetProperties(hwnd, sz),
                    &self->preview_rt_
                );
            }
            if (self->preview_rt_) {
                self->preview_rt_->Resize(D2D1::SizeU(static_cast<UINT32>(rc.right), static_cast<UINT32>(rc.bottom)));
                self->preview_rt_->SetDpi(96.0f * self->dpi_scale_, 96.0f * self->dpi_scale_);
                const float area_w = static_cast<float>(rc.right) / self->dpi_scale_;
                const float area_h = static_cast<float>(rc.bottom) / self->dpi_scale_;

                self->preview_rt_->BeginDraw();
                self->preview_rt_->SetTransform(D2D1::Matrix3x2F::Identity());
                self->preview_rt_->Clear(self->dark_mode_
                    ? D2D1::ColorF(0.133f, 0.145f, 0.184f, 1.0f)
                    : D2D1::ColorF(0.968f, 0.973f, 0.980f, 1.0f));

                // Draw subtle framed desktop-like backdrop so glass/dark/paper skins pop cleanly
                const D2D1_ROUNDED_RECT stage_rr = D2D1::RoundedRect(D2D1::RectF(0.5f, 0.5f, area_w - 0.5f, area_h - 0.5f), 8.0f, 8.0f);
                ID2D1SolidColorBrush* stage_bg = nullptr;
                const bool dark_stage = self->dark_mode_ || (self->config_.candidate_theme == CandidateThemePref::InkDark);
                const D2D1_COLOR_F stage_col = dark_stage
                    ? D2D1::ColorF(0.16f, 0.18f, 0.23f, 1.0f)
                    : D2D1::ColorF(0.92f, 0.94f, 0.97f, 1.0f);
                if (SUCCEEDED(self->preview_rt_->CreateSolidColorBrush(stage_col, &stage_bg)) && stage_bg) {
                    self->preview_rt_->FillRoundedRectangle(stage_rr, stage_bg);
                    stage_bg->Release();
                }
                ID2D1SolidColorBrush* stage_border = nullptr;
                if (SUCCEEDED(self->preview_rt_->CreateSolidColorBrush(
                        self->dark_mode_ ? D2D1::ColorF(1, 1, 1, 0.10f) : D2D1::ColorF(0, 0, 0, 0.08f), &stage_border)) && stage_border) {
                    self->preview_rt_->DrawRoundedRectangle(stage_rr, stage_border, 1.0f);
                    stage_border->Release();
                }

                KeyResultPayload sample;
                sample.consumed = true;
                sample.preedit_text = "zhuo'shu'ru'fa";
                sample.preedit_caret_utf16 = 14;
                sample.candidates = {
                    {"\xE5\x8D\x93\xE8\xBE\x93\xE5\x85\xA5\xE6\xB3\x95", ""},
                    {"\xE5\x8D\x93", ""},
                    {"\xE6\x8B\x99", ""},
                };
                sample.highlighted_index = 0;
                sample.total_pages = 2;
                sample.has_next_page = true;

                const float fsz = static_cast<float>(self->config_.candidate_font_size);
                const CandidateLayoutResult layout = CandidateWindow::ComputeDWriteLayout(
                    self->dwrite_factory_,
                    sample,
                    self->config_.candidate_orientation,
                    fsz
                );
                const float ox = std::max(12.0f, (area_w - layout.width) * 0.5f);
                const float oy = std::max(8.0f, (area_h - layout.height) * 0.5f);
                self->preview_rt_->SetTransform(D2D1::Matrix3x2F::Translation(ox, oy));

                CandidateWindow::DrawSoftShadow(self->preview_rt_, layout.width, layout.height, layout.corner_radius);
                const CandidatePalette palette = GetCandidatePalette(self->config_.candidate_theme, IsWindowsSystemDarkMode());
                CandidateWindow::PaintIntoTarget(
                    self->preview_rt_,
                    self->dwrite_factory_,
                    layout,
                    palette,
                    sample.preedit_text,
                    sample.preedit_caret_utf16,
                    fsz,
                    -1,
                    false,
                    false,
                    false,
                    false,
                    true
                );

                self->preview_rt_->SetTransform(D2D1::Matrix3x2F::Identity());
                if (FAILED(self->preview_rt_->EndDraw())) {
                    self->preview_rt_->Release();
                    self->preview_rt_ = nullptr;
                }
            }
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CALLBACK PreferencesWindow::WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        return TRUE;
    }
    auto* self = reinterpret_cast<PreferencesWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) return self->HandleMessage(msg, wParam, lParam);
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT PreferencesWindow::HandleMessage(UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            HDC hdc = BeginPaint(hwnd_, &ps);
            RECT cr{};
            GetClientRect(hwnd_, &cr);
            const int nav_w = ScalePx(190, dpi_scale_);
            RECT sb_rc{0, 0, nav_w, cr.bottom};
            FillRect(hdc, &sb_rc, sidebar_brush_);
            RECT div_rc{nav_w, 0, nav_w + ScalePx(1, dpi_scale_), cr.bottom};
            HBRUSH div_br = CreateSolidBrush(dark_mode_ ? RGB(47, 51, 64) : RGB(228, 230, 236));
            FillRect(hdc, &div_rc, div_br);
            DeleteObject(div_br);
            RECT body_rc{nav_w + ScalePx(1, dpi_scale_), 0, cr.right, cr.bottom};
            FillRect(hdc, &body_rc, canvas_brush_);
            EndPaint(hwnd_, &ps);
            return 0;
        }

        case WM_CTLCOLORLISTBOX: {
            if (reinterpret_cast<HWND>(lParam) == nav_list_) {
                return reinterpret_cast<LRESULT>(sidebar_brush_);
            }
            break;
        }

        case WM_DRAWITEM: {
            const auto* dis = reinterpret_cast<const DRAWITEMSTRUCT*>(lParam);
            if (dis && dis->CtlID == IDC_NAV_LIST) {
                PaintSidebarItem(dis);
                return TRUE;
            }
            break;
        }

        case WM_CLOSE:
            if (!shutting_down_) {
                ShowWindow(hwnd_, SW_HIDE);
                return 0;
            }
            break;

        case WM_HSCROLL:
            if (reinterpret_cast<HWND>(lParam) == slider_font_) {
                const int fsz = std::clamp(static_cast<int>(SendMessageW(slider_font_, TBM_GETPOS, 0, 0)), 12, 22);
                const std::wstring lbl = std::to_wstring(fsz) + L" pt";
                SetWindowTextW(lbl_font_val_, lbl.c_str());
                SaveToManager();
                return 0;
            }
            break;

        case WM_COMMAND: {
            const WORD id = LOWORD(wParam);
            const WORD code = HIWORD(wParam);

            if (id == IDC_NAV_LIST && code == LBN_SELCHANGE) {
                const LRESULT sel = SendMessageW(nav_list_, LB_GETCURSEL, 0, 0);
                if (sel >= 0 && sel < 7) {
                    SwitchTab(static_cast<PrefTab>(sel));
                }
                return 0;
            }

            if (id == IDC_BTN_ADD_APP) {
                AddAsciiDefaultApp();
                return 0;
            }

            if (id == IDC_BTN_DEL_APP) {
                const LRESULT sel = SendMessageW(list_apps_, LB_GETCURSEL, 0, 0);
                if (sel >= 0 && static_cast<size_t>(sel) < config_.ascii_default_apps.size()) {
                    config_.ascii_default_apps.erase(config_.ascii_default_apps.begin() + sel);
                    SendMessageW(list_apps_, LB_DELETESTRING, static_cast<WPARAM>(sel), 0);
                    SaveToManager();
                }
                return 0;
            }

            if (id == IDC_BTN_IMPORT_LEX) {
                ImportLexiconFromPathDialog();
                return 0;
            }
            if (id == IDC_BTN_EXPORT_LEX) {
                ExportUserTsvDialog();
                return 0;
            }
            if (id == IDC_BTN_RESET_LEX) {
                if (MessageBoxW(hwnd_, L"\u786E\u5B9A\u8981\u6E05\u7A7A\u6240\u6709\u7528\u6237\u81EA\u5B66\u4E60\u8BCD\u5E93\u8BB0\u5F55\u5417\uFF1F", L"\u5353\u8F93\u5165\u6CD5", MB_YESNO | MB_ICONWARNING) == IDYES) {
                    if (manager_ && manager_->ResetUserDict()) {
                        lexicon_status_ = "\xE5\xB7\xB2\xE6\xB8\x85\xE7\xA9\xBA\xE7\x94\xA8\xE6\x88\xB7\xE8\xAF\x8D\xE5\xBA\x93";
                        RefreshStatsAndStatus();
                    }
                }
                return 0;
            }

            if (id == IDC_BTN_ADD_PHRASE) {
                AddCustomPhrase();
                return 0;
            }
            if (id == IDC_BTN_DEL_PHRASE && manager_) {
                const LRESULT sel = SendMessageW(list_phrases_, LB_GETCURSEL, 0, 0);
                if (sel >= 0 && static_cast<size_t>(sel) < phrases_.size()) {
                    phrases_.erase(phrases_.begin() + sel);
                    manager_->SaveAndReloadCustomPhrases(phrases_);
                    LoadFromManager();
                }
                return 0;
            }

            if (id == IDC_BTN_SHOT_DEFAULT) {
                config_.screenshot_vk = 0x41;
                config_.screenshot_modifiers = ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT;
                InvalidateRect(edit_shot_hotkey_, nullptr, FALSE);
                SaveToManager();
                return 0;
            }
            if (id == IDC_BTN_SHOT_NOW) {
                if (callbacks_.on_begin_screenshot) {
                    callbacks_.on_begin_screenshot();
                }
                return 0;
            }
            if (id == IDC_BTN_UPDATE_ACTION) {
                if (callbacks_.query_update_state) {
                    const UpdateStateSnapshot snap = callbacks_.query_update_state();
                    if ((snap.stage == UpdateStage::Available || snap.stage == UpdateStage::ReadyToUpgrade || snap.stage == UpdateStage::Error) &&
                        !snap.target_version.empty() && !snap.download_url.empty()) {
                        if (callbacks_.on_start_upgrade) callbacks_.on_start_upgrade();
                    } else if (callbacks_.on_check_updates) {
                        callbacks_.on_check_updates();
                    }
                }
                return 0;
            }

            if (code == CBN_SELCHANGE || code == BN_CLICKED) {
                if (id >= IDC_COMBO_SHIFT && id <= IDC_CHK_SHOT_SOUND) {
                    SaveToManager();
                    return 0;
                }
            }
            break;
        }
    }
    return DefWindowProcW(hwnd_, msg, wParam, lParam);
}

} // namespace zhuo::win
