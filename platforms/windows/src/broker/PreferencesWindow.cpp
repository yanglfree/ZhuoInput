#include "PreferencesWindow.h"

#include "CandidateWindow.h"
#include "ZhuoBrokerProtocol.h"
#include "ZhuoCandidateLayout.h"

#include <commctrl.h>
#include <commdlg.h>

#include <algorithm>
#include <cstdio>
#include <fstream>
#include <sstream>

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

} // namespace

PreferencesWindow::~PreferencesWindow() {
    Destroy();
}

bool PreferencesWindow::Create(HINSTANCE hInstance, BrokerSessionManager* manager, Callbacks callbacks) {
    hinstance_ = hInstance;
    manager_ = manager;
    callbacks_ = std::move(callbacks);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = &PreferencesWindow::WndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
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

    hwnd_ = CreateWindowExW(
        0,
        wc.lpszClassName,
        L"\u5353\u8F93\u5165\u6CD5\u504F\u597D\u8BBE\u7F6E",
        WS_OVERLAPPEDWINDOW & ~WS_MAXIMIZEBOX,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        780,
        560,
        nullptr,
        nullptr,
        hInstance,
        this
    );
    if (!hwnd_) return false;

    const UINT dpi = GetDpiForWindow(hwnd_);
    dpi_scale_ = dpi > 0 ? (static_cast<float>(dpi) / 96.0f) : 1.0f;
    SetWindowPos(hwnd_, nullptr, 0, 0, ScalePx(780, dpi_scale_), ScalePx(560, dpi_scale_), SWP_NOMOVE | SWP_NOZORDER);

    ui_font_ = CreateFontW(
        -ScalePx(14, dpi_scale_), 0, 0, 0, FW_REGULAR, FALSE, FALSE, FALSE,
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
    if (ui_font_) {
        DeleteObject(ui_font_);
        ui_font_ = nullptr;
    }
    if (title_font_) {
        DeleteObject(title_font_);
        title_font_ = nullptr;
    }
    if (mono_font_) {
        DeleteObject(mono_font_);
        mono_font_ = nullptr;
    }
}

void PreferencesWindow::Show(PrefTab initial_tab) {
    if (!hwnd_) return;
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
    const int nav_w = ScalePx(170, dpi_scale_);
    const int page_x = nav_w + ScalePx(16, dpi_scale_);
    const int page_w = cr.right - page_x - ScalePx(16, dpi_scale_);
    const int page_h = cr.bottom - ScalePx(24, dpi_scale_);

    nav_list_ = CreateWindowExW(
        WS_EX_CLIENTEDGE,
        L"LISTBOX",
        L"",
        WS_CHILD | WS_VISIBLE | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT,
        ScalePx(10, dpi_scale_),
        ScalePx(12, dpi_scale_),
        nav_w - ScalePx(10, dpi_scale_),
        page_h,
        hwnd_,
        reinterpret_cast<HMENU>(IDC_NAV_LIST),
        hinstance_,
        nullptr
    );
    const wchar_t* tabs[] = {
        L"  \u5E38\u89C4",
        L"  \u62FC\u97F3\u4E0E\u53CC\u62FC",
        L"  \u667A\u80FD\u8F93\u5165",
        L"  \u8BCD\u5E93\u4E0E\u8FC1\u79FB",
        L"  \u81EA\u5B9A\u4E49\u77ED\u8BED",
        L"  \u5916\u89C2\u4E0E\u5FEB\u6377\u952E",
        L"  \u622A\u56FE",
    };
    for (const auto* t : tabs) {
        SendMessageW(nav_list_, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(t));
    }

    auto mk_page = [&](int idx) -> HWND {
        HWND p = CreateWindowExW(
            0,
            L"STATIC",
            L"",
            WS_CHILD,
            page_x,
            ScalePx(12, dpi_scale_),
            page_w,
            page_h,
            hwnd_,
            nullptr,
            hinstance_,
            nullptr
        );
        // Subclassing not needed because parent WndProc handles WM_COMMAND? Note: child controls inside STATIC send WM_COMMAND to STATIC, not hwnd_!
        // Therefore place all controls directly on hwnd_ or forward WM_COMMAND/WM_HSCROLL!
        page_panels_[idx] = p;
        return p;
    };
    for (int i = 0; i < 7; ++i) mk_page(i);

    // Helper: create controls as children of `hwnd_`? No, if we parent to page_panels_[i] we can toggle ShowWindow(page_panels_[i]) easily!
    // Let's hook page_panels_[i]'s WndProc to forward WM_COMMAND, WM_HSCROLL, WM_NOTIFY to hwnd_!
    static WNDPROC s_orig_static_proc = nullptr;
    for (int i = 0; i < 7; ++i) {
        WNDPROC prev = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
            page_panels_[i],
            GWLP_WNDPROC,
            reinterpret_cast<LONG_PTR>(+[](HWND h, UINT m, WPARAM wp, LPARAM lp) -> LRESULT {
                if (m == WM_COMMAND || m == WM_HSCROLL || m == WM_NOTIFY) {
                    return SendMessageW(GetParent(h), m, wp, lp);
                }
                return CallWindowProcW(s_orig_static_proc ? s_orig_static_proc : DefWindowProcW, h, m, wp, lp);
            })
        ));
        if (!s_orig_static_proc) s_orig_static_proc = prev;
        SetWindowLongPtrW(page_panels_[i], GWL_STYLE, GetWindowLongPtrW(page_panels_[i], GWL_STYLE) | WS_CLIPCHILDREN);
    }

    auto s = [this](int dip) { return ScalePx(dip, dpi_scale_); };
    auto mk_title = [&](HWND p, const wchar_t* txt) {
        HWND h = CreateWindowW(L"STATIC", txt, WS_CHILD | WS_VISIBLE, 0, 0, s(400), s(30), p, nullptr, hinstance_, nullptr);
        SendMessageW(h, WM_SETFONT, reinterpret_cast<WPARAM>(title_font_), TRUE);
    };
    auto mk_label = [&](HWND p, const wchar_t* txt, int x, int y, int w, int h) -> HWND {
        return CreateWindowW(L"STATIC", txt, WS_CHILD | WS_VISIBLE, s(x), s(y), s(w), s(h), p, nullptr, hinstance_, nullptr);
    };
    auto mk_check = [&](HWND p, const wchar_t* txt, int x, int y, int w, WORD id) -> HWND {
        return CreateWindowW(L"BUTTON", txt, WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, s(x), s(y), s(w), s(24), p, reinterpret_cast<HMENU>(id), hinstance_, nullptr);
    };
    auto mk_combo = [&](HWND p, int x, int y, int w, WORD id) -> HWND {
        return CreateWindowW(L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | CBS_DROPDOWNLIST | WS_VSCROLL, s(x), s(y), s(w), s(200), p, reinterpret_cast<HMENU>(id), hinstance_, nullptr);
    };
    auto mk_btn = [&](HWND p, const wchar_t* txt, int x, int y, int w, int h, WORD id) -> HWND {
        return CreateWindowW(L"BUTTON", txt, WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON, s(x), s(y), s(w), s(h), p, reinterpret_cast<HMENU>(id), hinstance_, nullptr);
    };

    // Page 0: General
    {
        HWND p = page_panels_[0];
        mk_title(p, L"\u5E38\u89C4\u8BBE\u7F6E");
        mk_label(p, L"\u6309 Shift \u5207\u6362\u4E2D\u82F1\u6587\u65F6\uFF1A", 0, 42, 175, 24);
        combo_shift_ = mk_combo(p, 180, 38, 260, IDC_COMBO_SHIFT);
        SendMessageW(combo_shift_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u4E0A\u5C4F\u5DF2\u8F93\u5165\u82F1\u6587\u5E76\u5207\u6362"));
        SendMessageW(combo_shift_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u4E0A\u5C4F\u9996\u5019\u9009\u4E2D\u6587\u5E76\u5207\u6362"));
        SendMessageW(combo_shift_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6E05\u7A7A\u672A\u4E0A\u5C4F\u5B57\u6BCD\u5E76\u5207\u6362"));

        mk_label(p, L"\u6BCF\u9875\u5019\u9009\u8BCD\u4E2A\u6570\uFF1A", 0, 74, 175, 24);
        combo_page_size_ = mk_combo(p, 180, 70, 80, IDC_COMBO_PAGESIZE);
        for (int n = 5; n <= 9; ++n) {
            const std::wstring ns = std::to_wstring(n);
            SendMessageW(combo_page_size_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(ns.c_str()));
        }

        chk_hud_ = mk_check(p, L"\u5207\u6362\u4E2D/\u82F1\u6216\u7B80/\u7E41\u65F6\u663E\u793A\u6D6E\u52A8\u63D0\u793A\u5FBD\u6807", 0, 102, 460, IDC_CHK_HUD);
        chk_statusbar_ = mk_check(p, L"\u663E\u793A\u684C\u9762\u6D6E\u52A8\u72B6\u6001\u680F\uFF08\u5207\u6362\u5230\u5353\u8F93\u5165\u6CD5\u65F6\u5F39\u51FA\u5FEB\u6377\u5DE5\u5177\u6761\uFF09", 0, 128, 490, IDC_CHK_STATUSBAR);
        chk_autostart_ = mk_check(p, L"\u767B\u5F55 Windows \u65F6\u81EA\u52A8\u542F\u52A8 ZhuoBroker \u540E\u53F0\u670D\u52A1", 0, 154, 460, IDC_CHK_AUTOSTART);
        chk_autoupdate_ = mk_check(p, L"\u81EA\u52A8\u68C0\u6D4B\u65B0\u7248\u672C\uFF08\u53D1\u73B0\u65B0\u7248\u65F6\u5728\u72B6\u6001\u680F\u63D0\u793A\u5E76\u652F\u6301\u65E0\u611F\u5347\u7EA7\uFF09", 0, 180, 500, IDC_CHK_AUTOUPDATE);

        lbl_update_status_ = mk_label(p, L"\u5F53\u524D\u7248\u672C v0.2.0", 0, 212, 390, 22);
        btn_update_action_ = mk_btn(p, L"\u68C0\u67E5\u66F4\u65B0", 398, 208, 120, 26, IDC_BTN_UPDATE_ACTION);

        mk_label(p, L"\u5206\u5E94\u7528\u81EA\u52A8\u5207\u6362\u82F1\u6587\u6A21\u5F0F\uFF08\u8FDB\u7A0B\u540D\uFF0C\u5982 WindowsTerminal.exe / Code.exe\uFF09\uFF1A", 0, 246, 540, 22);
        list_apps_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"", WS_CHILD | WS_VISIBLE | WS_VSCROLL | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT, 0, s(272), s(400), s(142), p, reinterpret_cast<HMENU>(IDC_LIST_APPS), hinstance_, nullptr);
        edit_app_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL, 0, s(422), s(280), s(26), p, reinterpret_cast<HMENU>(IDC_EDIT_APP), hinstance_, nullptr);
        mk_btn(p, L"\u6DFB\u52A0", 290, 422, 80, 26, IDC_BTN_ADD_APP);
        mk_btn(p, L"\u79FB\u9664\u9009\u4E2D", 412, 272, 96, 28, IDC_BTN_DEL_APP);
    }

    // Page 1: Pinyin & Fuzzy
    {
        HWND p = page_panels_[1];
        mk_title(p, L"\u62FC\u97F3\u4E0E\u53CC\u62FC");
        mk_label(p, L"\u62FC\u97F3\u65B9\u6848\uFF1A", 0, 44, 120, 24);
        combo_schema_ = mk_combo(p, 125, 40, 220, IDC_COMBO_SCHEMA);
        const wchar_t* schemas[] = {L"\u5168\u62FC", L"\u5C0F\u9E64\u53CC\u62FC", L"\u81EA\u7136\u7801\u53CC\u62FC", L"\u641C\u72D7\u53CC\u62FC", L"\u5FAE\u8F6F\u53CC\u62FC", L"\u667A\u80FDABC\u53CC\u62FC"};
        for (const auto* sc : schemas) SendMessageW(combo_schema_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(sc));

        mk_label(p, L"\u6A21\u7CCA\u97F3\u8BBE\u7F6E\uFF1A", 0, 88, 200, 24);
        const wchar_t* fuzzy_labels[12] = {
            L"z = zh", L"c = ch", L"s = sh", L"n = l", L"f = h", L"r = l",
            L"k = g", L"an = ang", L"en = eng", L"in = ing", L"ian = iang", L"uan = uang"
        };
        for (int i = 0; i < 12; ++i) {
            const int col = i % 3;
            const int row = i / 3;
            chk_fuzzy_[i] = mk_check(p, fuzzy_labels[i], col * 165, 120 + row * 34, 150, static_cast<WORD>(IDC_CHK_FUZZY_BASE + i));
        }
    }

    // Page 2: Smart Input
    {
        HWND p = page_panels_[2];
        mk_title(p, L"\u667A\u80FD\u8F93\u5165");
        chk_smart_punct_ = mk_check(p, L"\u667A\u80FD\u6570\u5B57\u6807\u70B9\uFF08\u6570\u5B57\u540E\u7D27\u8DDF . \u6216 : \u4FDD\u6301\u534A\u89D2\uFF0C\u5982 3.14\u300114:30\uFF09", 0, 48, 520, IDC_CHK_SMART_PUNCT);
        chk_abbrev_ = mk_check(p, L"\u542F\u7528\u7B80\u62FC / \u8D85\u7EA7\u7B80\u62FC\uFF08\u5982 sgsrf -> \u641C\u72D7\u8F93\u5165\u6CD5\uFF09", 0, 84, 520, IDC_CHK_ABBREV);
        chk_typo_ = mk_check(p, L"\u667A\u80FD\u62FC\u5199\u7EA0\u9519\uFF08\u81EA\u52A8\u5BB9\u9519\u6309\u952E\u6362\u4F4D\u3001\u8BEF\u89E6\u4E0E\u6F0F\u6309\uFF0C\u5982 ygno -> \u7528\uFF09", 0, 120, 520, IDC_CHK_TYPO);
        chk_vmode_ = mk_check(p, L"\u542F\u7528 v \u6A21\u5F0F\uFF08v12*34 \u8BA1\u7B97\u3001v123.4 \u5927\u5199\u91D1\u989D\u3001vGitHub \u82F1\u6587\u76F4\u901A\uFF09", 0, 156, 520, IDC_CHK_VMODE);
        chk_macros_ = mk_check(p, L"\u542F\u7528\u52A8\u6001\u65E5\u671F\u65F6\u95F4\u5B8F\uFF08rq \u65E5\u671F\u3001sj \u65F6\u95F4\u3001xq \u661F\u671F\uFF09", 0, 192, 520, IDC_CHK_MACROS);
        chk_camel_ = mk_check(p, L"\u9A7C\u5CF0\u82F1\u6587\u81EA\u52A8\u4FDD\u7559\u539F\u8BCD\u5019\u9009", 0, 228, 520, IDC_CHK_CAMEL);
        chk_english_ = mk_check(p, L"\u82F1\u6587\u5019\u9009\u4E0E\u8054\u60F3\uFF08\u8F93\u5165\u7684\u82F1\u6587\u8FDB\u5165\u5019\u9009\u5E76\u8BB0\u5FC6\uFF0C\u5982 wind -> windows\uFF09", 0, 264, 540, IDC_CHK_ENGLISH);
    }

    // Page 3: Lexicon & Migration
    {
        HWND p = page_panels_[3];
        mk_title(p, L"\u8BCD\u5E93\u4E0E\u8FC1\u79FB");
        mk_label(p, L"\u672C\u5730\u8BCD\u5E93\u7EDF\u8BA1\uFF08\u7EAF\u672C\u5730 mmap / WAL \u5B58\u50A8\uFF0C\u96F6\u4E91\u7AEF\u4E0A\u4F20\uFF09\uFF1A", 0, 44, 520, 24);
        for (int i = 0; i < 5; ++i) {
            lbl_stats_[i] = mk_label(p, L"...", 12, 74 + i * 26, 480, 22);
        }
        mk_btn(p, L"\u5BFC\u5165\u641C\u72D7 .scel / Rime .yaml / .tsv...", 0, 220, 250, 30, IDC_BTN_IMPORT_LEX);
        mk_btn(p, L"\u5BFC\u51FA\u7528\u6237\u8BCD\u5E93 (.tsv)...", 262, 220, 175, 30, IDC_BTN_EXPORT_LEX);
        mk_btn(p, L"\u6E05\u7A7A\u7528\u6237\u81EA\u5B66\u4E60\u8BB0\u5F55", 0, 262, 180, 30, IDC_BTN_RESET_LEX);
        lbl_lex_status_ = mk_label(p, L"", 0, 306, 540, 44);
    }

    // Page 4: Custom Phrases
    {
        HWND p = page_panels_[4];
        mk_title(p, L"\u81EA\u5B9A\u4E49\u77ED\u8BED");
        mk_label(p, L"\u7F29\u5199\uFF1A", 0, 46, 52, 24);
        edit_phrase_code_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL, s(54), s(44), s(100), s(26), p, reinterpret_cast<HMENU>(IDC_EDIT_PHRASE_CODE), hinstance_, nullptr);
        mk_label(p, L"\u4E0A\u5C4F\u6587\u672C\uFF1A", 166, 46, 76, 24);
        edit_phrase_text_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL, s(246), s(44), s(210), s(26), p, reinterpret_cast<HMENU>(IDC_EDIT_PHRASE_TEXT), hinstance_, nullptr);
        mk_btn(p, L"\u6DFB\u52A0", 466, 44, 72, 26, IDC_BTN_ADD_PHRASE);

        list_phrases_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"LISTBOX", L"", WS_CHILD | WS_VISIBLE | WS_VSCROLL | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT, 0, s(84), s(440), s(340), p, reinterpret_cast<HMENU>(IDC_LIST_PHRASES), hinstance_, nullptr);
        mk_btn(p, L"\u5220\u9664\u9009\u4E2D", 452, 84, 88, 28, IDC_BTN_DEL_PHRASE);
    }

    // Page 5: Appearance & Shortcuts
    {
        HWND p = page_panels_[5];
        mk_title(p, L"\u5916\u89C2\u4E0E\u5FEB\u6377\u952E");
        mk_label(p, L"\u6392\u5217\u65B9\u5411\uFF1A", 0, 44, 90, 24);
        combo_orient_ = mk_combo(p, 95, 40, 130, IDC_COMBO_ORIENT);
        SendMessageW(combo_orient_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6A2A\u6392"));
        SendMessageW(combo_orient_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u7AD6\u6392"));

        mk_label(p, L"\u4E3B\u9898\u76AE\u80A4\uFF1A", 245, 44, 90, 24);
        combo_theme_ = mk_combo(p, 340, 40, 160, IDC_COMBO_THEME);
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u7CFB\u7EDF\u6BDB\u73BB\u7483"));
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u7ECF\u5178\u84DD\u767D"));
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6DF1\u9083\u58A8\u9ED1"));
        SendMessageW(combo_theme_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u6696\u767D\u62A4\u773C"));

        mk_label(p, L"\u5B57\u4F53\u5927\u5C0F\uFF1A", 0, 82, 90, 24);
        slider_font_ = CreateWindowExW(0, TRACKBAR_CLASSW, L"", WS_CHILD | WS_VISIBLE | TBS_AUTOTICKS, s(95), s(78), s(200), s(28), p, reinterpret_cast<HMENU>(IDC_SLIDER_FONT), hinstance_, nullptr);
        SendMessageW(slider_font_, TBM_SETRANGE, TRUE, MAKELPARAM(12, 22));
        lbl_font_val_ = mk_label(p, L"15 pt", 304, 82, 60, 24);

        mk_label(p, L"\u5DE6\u53F3\u65B9\u5411\u952E\uFF1A", 0, 118, 90, 24);
        combo_arrow_ = mk_combo(p, 95, 114, 240, IDC_COMBO_ARROW);
        SendMessageW(combo_arrow_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u79FB\u52A8\u5019\u9009\u9AD8\u4EAE"));
        SendMessageW(combo_arrow_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u5728\u62FC\u97F3\u4E32\u4E2D\u6309\u97F3\u8282\u79FB\u52A8\u5149\u6807"));

        mk_label(p, L"\u5B9E\u65F6\u9884\u89C8\uFF1A", 0, 154, 120, 22);
        preview_hwnd_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"ZhuoPrefPreviewWnd", L"", WS_CHILD | WS_VISIBLE, 0, s(178), s(520), s(118), p, nullptr, hinstance_, this);

        mk_label(
            p,
            L"\u5E38\u7528\u5FEB\u6377\u952E\uFF1A\n"
            L"\x2022 \u5355\u51FB Shift\uFF1A\u4E2D/\u82F1\u6587\u5FEB\u901F\u5207\u6362   \x2022 Ctrl + .\uFF1A\u4E2D/\u82F1\u6587\u6807\u70B9\u5207\u6362\n"
            L"\x2022 Ctrl + Shift + F\uFF1A\u7B80/\u7E41\u4F53\u5207\u6362   \x2022 Alt + \u2190 / \u2192\uFF1A\u9010\u5B57\u6BCD\u79FB\u52A8\u62FC\u97F3\u5149\u6807\n"
            L"\x2022 - / = \u6216 [ / ]\uFF1A\u5019\u9009\u8BCD\u7FFB\u9875   \x2022 Ctrl + Backspace\uFF1A\u5220\u9664/\u5C4F\u853D\u5F53\u524D\u9AD8\u4EAE\u8BCD\n"
            L"\x2022 Enter\uFF1A\u4E0A\u5C4F\u539F\u59CB\u82F1\u6587\u4E32   \x2022 Esc\uFF1A\u6E05\u7A7A\u5F53\u524D\u62FC\u97F3",
            0, 310, 540, 110
        );
    }

    // Page 6: Screenshot
    {
        HWND p = page_panels_[6];
        mk_title(p, L"\u622A\u56FE\uFF08\u4EFF\u5FAE\u4FE1\uFF09");
        chk_shot_enabled_ = mk_check(p, L"\u542F\u7528\u622A\u56FE\u529F\u80FD\uFF08\u5168\u5C40\u5FEB\u6377\u952E\uFF0C\u4EC5\u672C\u5730\u5904\u7406\u3001\u4E0D\u4E0A\u4F20\uFF09", 0, 46, 480, IDC_CHK_SHOT_ENABLED);
        mk_label(p, L"\u622A\u56FE\u5FEB\u6377\u952E\uFF1A", 0, 84, 100, 24);
        edit_shot_hotkey_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"Ctrl+Alt+A", WS_CHILD | WS_VISIBLE | ES_READONLY | ES_CENTER, s(106), s(80), s(160), s(28), p, reinterpret_cast<HMENU>(IDC_EDIT_SHOT_HOTKEY), hinstance_, nullptr);
        SetWindowLongPtrW(edit_shot_hotkey_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
        orig_hotkey_edit_proc_ = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(edit_shot_hotkey_, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(&PreferencesWindow::HotkeyRecorderProc)));
        mk_btn(p, L"\u6062\u590D\u9ED8\u8BA4", 276, 80, 88, 28, IDC_BTN_SHOT_DEFAULT);
        mk_btn(p, L"\u7ACB\u5373\u622A\u56FE", 374, 80, 88, 28, IDC_BTN_SHOT_NOW);
        lbl_shot_status_ = mk_label(p, L"\u70B9\u51FB\u8F93\u5165\u6846\u540E\u6309\u4E0B\u7EC4\u5408\u952E\uFF08\u9700\u81F3\u5C11\u4E24\u4E2A\u4FEE\u9970\u952E\uFF0C\u5982 Ctrl+Alt+A\uFF09", 0, 118, 530, 36);

        mk_label(p, L"\u6309 Enter / \u70B9\u51FB\u5B8C\u6210\u65F6\uFF1A", 0, 166, 175, 24);
        combo_shot_action_ = mk_combo(p, 180, 162, 220, IDC_COMBO_SHOT_ACTION);
        SendMessageW(combo_shot_action_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u590D\u5236\u5230\u526A\u8D34\u677F"));
        SendMessageW(combo_shot_action_, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(L"\u53E6\u5B58\u4E3A PNG \u6587\u4EF6"));

        chk_shot_highlight_ = mk_check(p, L"\u9F20\u6807\u60AC\u505C\u65F6\u9AD8\u4EAE\u7A97\u53E3\uFF08\u5355\u51FB\u76F4\u63A5\u9009\u4E2D\u6574\u4E2A\u7A97\u53E3\uFF09", 0, 204, 480, IDC_CHK_SHOT_HIGHLIGHT);
        chk_shot_sound_ = mk_check(p, L"\u590D\u5236\u5230\u526A\u8D34\u677F\u65F6\u64AD\u653E\u63D0\u793A\u97F3", 0, 238, 420, IDC_CHK_SHOT_SOUND);

        mk_label(
            p,
            L"\u64CD\u4F5C\u8BF4\u660E\uFF1A\n"
            L"\x2022 \u62D6\u62FD\u9009\u62E9\u533A\u57DF\uFF0C\u6216\u5355\u51FB\u9AD8\u4EAE\u7684\u7A97\u53E3\u76F4\u63A5\u9009\u4E2D\u6574\u4E2A\u7A97\u53E3\n"
            L"\x2022 \u5DE5\u5177\u680F\uFF1A\u77E9\u5F62 / \u692D\u5706 / \u7BAD\u5934 / \u753B\u7B14 / \u9A6C\u8D5B\u514B / \u6587\u5B57\uFF0CCtrl+Z \u64A4\u9500\n"
            L"\x2022 Enter \u6216\u53CC\u51FB\u9009\u533A\u5B8C\u6210\uFF1BCtrl+C \u590D\u5236\uFF1BCtrl+S \u53E6\u5B58 PNG\uFF1BEsc \u53D6\u6D88",
            0, 286, 520, 96
        );
    }

    ApplyFontRecursive(hwnd_, ui_font_);
    for (int i = 0; i < 7; ++i) {
        ApplyFontRecursive(page_panels_[i], ui_font_);
    }
    if (HWND title = FindWindowExW(page_panels_[0], nullptr, L"STATIC", nullptr)) {
        SendMessageW(title, WM_SETFONT, reinterpret_cast<WPARAM>(title_font_), TRUE);
    }
    for (int i = 0; i < 7; ++i) {
        HWND first = GetWindow(page_panels_[i], GW_CHILD);
        if (first) SendMessageW(first, WM_SETFONT, reinterpret_cast<WPARAM>(title_font_), TRUE);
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

    // General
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

    // Pinyin & Fuzzy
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

    // Smart
    SendMessageW(chk_smart_punct_, BM_SETCHECK, config_.smart_numeric_punct ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_abbrev_, BM_SETCHECK, config_.enable_abbrev_pinyin ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_typo_, BM_SETCHECK, config_.enable_typo_correction ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_vmode_, BM_SETCHECK, config_.enable_v_mode ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_macros_, BM_SETCHECK, config_.enable_macros ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_camel_, BM_SETCHECK, config_.auto_english_camelcase ? BST_CHECKED : BST_UNCHECKED, 0);
    SendMessageW(chk_english_, BM_SETCHECK, config_.enable_english_candidates ? BST_CHECKED : BST_UNCHECKED, 0);

    // Custom phrases
    SendMessageW(list_phrases_, LB_RESETCONTENT, 0, 0);
    for (const auto& cp : phrases_) {
        const std::wstring line = Utf8ToWide(cp.code + "\t" + cp.text);
        SendMessageW(list_phrases_, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(line.c_str()));
    }

    // Appearance
    SendMessageW(combo_orient_, CB_SETCURSEL, config_.candidate_orientation == CandidateOrientationPref::Vertical ? 1 : 0, 0);
    SendMessageW(combo_theme_, CB_SETCURSEL, static_cast<int>(config_.candidate_theme), 0);
    const int fsz = std::clamp(static_cast<int>(config_.candidate_font_size + 0.5), 12, 22);
    SendMessageW(slider_font_, TBM_SETPOS, TRUE, fsz);
    const std::wstring fsz_txt = std::to_wstring(fsz) + L" pt";
    SetWindowTextW(lbl_font_val_, fsz_txt.c_str());
    SendMessageW(combo_arrow_, CB_SETCURSEL, config_.arrow_keys_mode == "preedit_caret" ? 1 : 0, 0);

    // Screenshot
    SendMessageW(chk_shot_enabled_, BM_SETCHECK, config_.screenshot_enabled ? BST_CHECKED : BST_UNCHECKED, 0);
    const std::wstring hk_w = Utf8ToWide(FormatScreenshotHotkey(ScreenshotHotkeySpec{config_.screenshot_vk, config_.screenshot_modifiers}));
    SetWindowTextW(edit_shot_hotkey_, hk_w.c_str());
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
        if (!info.warning.empty()) {
            msg = info.warning;
        } else if (!info.effective_hotkey.empty()) {
            msg = "\u5F53\u524D\u751F\u6548\uFF1A" + info.effective_hotkey + "\uFF08\u5728\u4EFB\u610F\u5E94\u7528\u4E2D\u6309\u4E0B\u5373\u53EF\u622A\u56FE\uFF09";
        } else {
            msg = "\u70B9\u51FB\u8F93\u5165\u6846\u540E\u6309\u4E0B\u7EC4\u5408\u952E\uFF08\u9700\u81F3\u5C11\u4E24\u4E2A\u4FEE\u9970\u952E\uFF09";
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
    if (reply_json.find("\"ok\":true") != std::string::npos) {
        lexicon_status_ = "\u5BFC\u5165\u6210\u529F\uFF1A" + reply_json;
    } else {
        lexicon_status_ = "\u5BFC\u5165\u7ED3\u679C\uFF1A" + reply_json;
    }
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

    std::ofstream out(WideToUtf8(file_buf), std::ios::binary | std::ios::trunc);
    if (out) {
        out.write(tsv.data(), static_cast<std::streamsize>(tsv.size()));
        lexicon_status_ = "\u5DF2\u5BFC\u51FA\u7528\u6237\u8BCD\u5E93";
    } else {
        lexicon_status_ = "\u5BFC\u51FA\u5931\u8D25";
    }
    RefreshStatsAndStatus();
}

void PreferencesWindow::RepaintPreview() {
    if (preview_hwnd_) {
        InvalidateRect(preview_hwnd_, nullptr, FALSE);
    }
}

LRESULT CALLBACK PreferencesWindow::HotkeyRecorderProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto* self = reinterpret_cast<PreferencesWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self) {
        if (msg == WM_SETFOCUS) {
            self->recording_hotkey_ = true;
            SetWindowTextW(hwnd, L"\u8BF7\u6309\u4E0B\u5FEB\u6377\u952E...");
            return 0;
        }
        if (msg == WM_KILLFOCUS) {
            self->recording_hotkey_ = false;
            const std::wstring txt = Utf8ToWide(FormatScreenshotHotkey(ScreenshotHotkeySpec{self->config_.screenshot_vk, self->config_.screenshot_modifiers}));
            SetWindowTextW(hwnd, txt.c_str());
            return 0;
        }
        if (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) {
            const uint32_t vk = static_cast<uint32_t>(wParam);
            if (vk == VK_ESCAPE) {
                SetFocus(self->hwnd_);
                return 0;
            }
            uint32_t mods = 0;
            if (GetKeyState(VK_CONTROL) & 0x8000) mods |= ZHUO_HOTKEY_MOD_CONTROL;
            if (GetKeyState(VK_MENU) & 0x8000) mods |= ZHUO_HOTKEY_MOD_ALT;
            if (GetKeyState(VK_SHIFT) & 0x8000) mods |= ZHUO_HOTKEY_MOD_SHIFT;
            if ((GetKeyState(VK_LWIN) & 0x8000) || (GetKeyState(VK_RWIN) & 0x8000)) mods |= ZHUO_HOTKEY_MOD_WIN;

            ScreenshotHotkeySpec spec{vk, mods};
            std::string err;
            if (ValidateScreenshotHotkey(spec, &err)) {
                self->config_.screenshot_vk = spec.vk;
                self->config_.screenshot_modifiers = spec.modifiers;
                self->recording_hotkey_ = false;
                SetWindowTextW(hwnd, Utf8ToWide(FormatScreenshotHotkey(spec)).c_str());
                self->SaveToManager();
                SetFocus(self->hwnd_);
            } else {
                SetWindowTextW(self->lbl_shot_status_, Utf8ToWide(err).c_str());
            }
            return 0;
        }
        if (msg == WM_CHAR || msg == WM_SYSCHAR) {
            return 0;
        }
    }
    WNDPROC base_proc = (self && self->orig_hotkey_edit_proc_) ? self->orig_hotkey_edit_proc_ : DefWindowProcW;
    return CallWindowProcW(base_proc, hwnd, msg, wParam, lParam);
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
                self->preview_rt_->BeginDraw();
                self->preview_rt_->Clear(D2D1::ColorF(0.94f, 0.95f, 0.97f, 1.0f));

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
                    true
                );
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
                const std::string app = WideToUtf8(GetWindowTextStr(edit_app_));
                if (!app.empty() && std::find(config_.ascii_default_apps.begin(), config_.ascii_default_apps.end(), app) == config_.ascii_default_apps.end()) {
                    config_.ascii_default_apps.push_back(app);
                    SetWindowTextW(edit_app_, L"");
                    SendMessageW(list_apps_, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(Utf8ToWide(app).c_str()));
                    SaveToManager();
                }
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
                        lexicon_status_ = "\u5DF2\u6E05\u7A7A\u7528\u6237\u8BCD\u5E93";
                        RefreshStatsAndStatus();
                    }
                }
                return 0;
            }

            if (id == IDC_BTN_ADD_PHRASE && manager_) {
                const std::string c = WideToUtf8(GetWindowTextStr(edit_phrase_code_));
                const std::string t = WideToUtf8(GetWindowTextStr(edit_phrase_text_));
                if (!c.empty() && !t.empty()) {
                    phrases_.push_back(CustomPhraseItem{c, t, 1});
                    manager_->SaveAndReloadCustomPhrases(phrases_);
                    SetWindowTextW(edit_phrase_code_, L"");
                    SetWindowTextW(edit_phrase_text_, L"");
                    LoadFromManager();
                }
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
                SetWindowTextW(edit_shot_hotkey_, L"Ctrl+Alt+A");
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
