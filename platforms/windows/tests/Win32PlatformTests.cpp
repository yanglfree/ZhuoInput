#include "../src/broker/AutoUpdater.h"
#include "../src/broker/BrokerPipeServer.h"
#include "../src/broker/CandidateWindow.h"
#include "../src/broker/FloatingStatusBarWindow.h"
#include "../src/broker/PreferencesWindow.h"
#include "../src/broker/ScreenshotOverlay.h"
#include "../src/broker/StatusHudWindow.h"
#include "../src/broker/UpdateDialogWindow.h"
#include "../src/tip/TipBrokerClient.h"
#include "ZhuoBrokerProtocol.h"
#include "ZhuoBrokerSessionManager.h"
#include "ZhuoCandidateLayout.h"
#include "ZhuoGuids.h"
#include "ZhuoTextService.h"

#include <cmath>
#include <commctrl.h>
#include <ctffunc.h>
#include <d2d1.h>
#include <dwrite.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace {

int g_win32_failures = 0;

#define WIN_CHECK(cond)                                                                           \
    do {                                                                                          \
        if (!(cond)) {                                                                            \
            std::cerr << "[WIN32 FAIL] " << __FILE__ << ":" << __LINE__ << " -> " << #cond << "\n"; \
            ++g_win32_failures;                                                                   \
        }                                                                                         \
    } while (0)

bool CaptureHwndToPng(HWND hwnd, const std::filesystem::path& out_path) {
    if (!hwnd || !IsWindow(hwnd)) return false;
    RECT rc{};
    if (!GetWindowRect(hwnd, &rc)) return false;
    const int w = rc.right - rc.left;
    const int h = rc.bottom - rc.top;
    if (w <= 0 || h <= 0) return false;

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = w;
    bmi.bmiHeader.biHeight = -h;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    HBITMAP bmp = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    bool ok = false;
    if (mem && bmp && bits) {
        HGDIOBJ old = SelectObject(mem, bmp);
        if (PrintWindow(hwnd, mem, PW_RENDERFULLCONTENT) ||
            BitBlt(mem, 0, 0, w, h, screen, rc.left, rc.top, SRCCOPY)) {
            std::vector<uint8_t> png;
            const size_t nbytes = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
            std::vector<uint8_t> bgra(nbytes);
            std::memcpy(bgra.data(), bits, nbytes);
            for (size_t i = 3; i < nbytes; i += 4) bgra[i] = 255;
            if (zhuo::win::EncodeBgraBufferToPng(bgra.data(), static_cast<uint32_t>(w), static_cast<uint32_t>(h), png)) {
                std::ofstream out(out_path, std::ios::binary | std::ios::trunc);
                out.write(reinterpret_cast<const char*>(png.data()), static_cast<std::streamsize>(png.size()));
                ok = static_cast<bool>(out);
            }
        }
        SelectObject(mem, old);
    }
    if (bmp) DeleteObject(bmp);
    if (mem) DeleteDC(mem);
    if (screen) ReleaseDC(nullptr, screen);
    return ok;
}

void DumpD2DCandidateSample(
    ID2D1Factory* d2d,
    IDWriteFactory* dwrite,
    const zhuo::win::KeyResultPayload& sample,
    const zhuo::win::ExpandedGridState& grid,
    zhuo::win::CandidateThemePref theme,
    zhuo::win::CandidateOrientationPref orient,
    bool dark,
    const std::filesystem::path& out_path
) {
    using namespace zhuo::win;
    const float fsz = 15.0f;
    const float pad = 12.0f;
    CandidateLayoutResult cl{};
    ExpandedGridLayoutResult el{};
    float w_dip = 0.0f, h_dip = 0.0f, cr = 10.0f;
    if (grid.active) {
        el = CandidateWindow::ComputeExpandedDWriteLayout(dwrite, sample, grid, fsz);
        w_dip = el.width;
        h_dip = el.height;
        cr = el.corner_radius;
    } else {
        cl = CandidateWindow::ComputeDWriteLayout(dwrite, sample, orient, fsz);
        w_dip = cl.width;
        h_dip = cl.height;
        cr = cl.corner_radius;
    }
    const int pw = static_cast<int>(std::ceil(w_dip + pad * 2.0f));
    const int ph = static_cast<int>(std::ceil(h_dip + pad * 2.0f));

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = pw;
    bmi.bmiHeader.biHeight = -ph;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    HBITMAP bmp = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f, 96.0f
    );
    ID2D1DCRenderTarget* rt = nullptr;
    if (mem && bmp && bits && SUCCEEDED(d2d->CreateDCRenderTarget(&props, &rt)) && rt) {
        HGDIOBJ old = SelectObject(mem, bmp);
        RECT brc{0, 0, pw, ph};
        rt->BindDC(mem, &brc);
        rt->BeginDraw();
        rt->Clear(dark ? D2D1::ColorF(0.11f, 0.12f, 0.15f, 1.0f) : D2D1::ColorF(0.93f, 0.94f, 0.96f, 1.0f));
        rt->SetTransform(D2D1::Matrix3x2F::Translation(pad, pad));
        CandidateWindow::DrawSoftShadow(rt, w_dip, h_dip, cr);
        const CandidatePalette pal = GetCandidatePalette(theme, dark);
        if (grid.active) {
            CandidateWindow::PaintExpandedIntoTarget(rt, dwrite, el, pal, sample.preedit_text, sample.preedit_caret_utf16, fsz, grid.filter, -1, false, false, false);
        } else {
            CandidateWindow::PaintIntoTarget(rt, dwrite, cl, pal, sample.preedit_text, sample.preedit_caret_utf16, fsz, -1, false, false, false, false, true);
        }
        rt->SetTransform(D2D1::Matrix3x2F::Identity());
        rt->EndDraw();
        rt->Release();

        std::vector<uint8_t> png;
        const size_t nbytes = static_cast<size_t>(pw) * static_cast<size_t>(ph) * 4;
        std::vector<uint8_t> bgra(nbytes);
        std::memcpy(bgra.data(), bits, nbytes);
        for (size_t i = 3; i < nbytes; i += 4) bgra[i] = 255;
        if (EncodeBgraBufferToPng(bgra.data(), static_cast<uint32_t>(pw), static_cast<uint32_t>(ph), png)) {
            std::ofstream out(out_path, std::ios::binary | std::ios::trunc);
            out.write(reinterpret_cast<const char*>(png.data()), static_cast<std::streamsize>(png.size()));
        }
        SelectObject(mem, old);
    }
    if (bmp) DeleteObject(bmp);
    if (mem) DeleteDC(mem);
    if (screen) ReleaseDC(nullptr, screen);
}

void DumpD2DStatusBarSample(
    ID2D1Factory* d2d,
    zhuo::win::FloatingStatusBarWindow& bar_wnd,
    const zhuo::win::StatusBarVisualState& st,
    zhuo::win::CandidateThemePref theme,
    bool dark,
    const std::filesystem::path& out_path
) {
    using namespace zhuo::win;
    const StatusBarLayoutResult layout = bar_wnd.ComputeDWriteLayout(st);
    const float pad = 10.0f;
    const int pw = static_cast<int>(std::ceil(layout.width + pad * 2.0f));
    const int ph = static_cast<int>(std::ceil(layout.height + pad * 2.0f));

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = pw;
    bmi.bmiHeader.biHeight = -ph;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    HBITMAP bmp = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f, 96.0f
    );
    ID2D1DCRenderTarget* rt = nullptr;
    if (mem && bmp && bits && SUCCEEDED(d2d->CreateDCRenderTarget(&props, &rt)) && rt) {
        HGDIOBJ old = SelectObject(mem, bmp);
        RECT brc{0, 0, pw, ph};
        rt->BindDC(mem, &brc);
        rt->BeginDraw();
        rt->Clear(dark ? D2D1::ColorF(0.11f, 0.12f, 0.15f, 1.0f) : D2D1::ColorF(0.93f, 0.94f, 0.96f, 1.0f));
        rt->SetTransform(D2D1::Matrix3x2F::Translation(pad, pad));
        CandidateWindow::DrawSoftShadow(rt, layout.width, layout.height, layout.corner_radius);
        bar_wnd.PaintTarget(rt, GetCandidatePalette(theme, dark));
        rt->SetTransform(D2D1::Matrix3x2F::Identity());
        rt->EndDraw();
        rt->Release();

        std::vector<uint8_t> png;
        const size_t nbytes = static_cast<size_t>(pw) * static_cast<size_t>(ph) * 4;
        std::vector<uint8_t> bgra(nbytes);
        std::memcpy(bgra.data(), bits, nbytes);
        for (size_t i = 3; i < nbytes; i += 4) bgra[i] = 255;
        if (EncodeBgraBufferToPng(bgra.data(), static_cast<uint32_t>(pw), static_cast<uint32_t>(ph), png)) {
            std::ofstream out(out_path, std::ios::binary | std::ios::trunc);
            out.write(reinterpret_cast<const char*>(png.data()), static_cast<std::streamsize>(png.size()));
        }
        SelectObject(mem, old);
    }
    if (bmp) DeleteObject(bmp);
    if (mem) DeleteDC(mem);
    if (screen) ReleaseDC(nullptr, screen);
}

void DumpD2DUpdateDialogSample(
    ID2D1Factory* d2d,
    IDWriteFactory* dwrite,
    const zhuo::win::UpdateStateSnapshot& snap,
    const std::filesystem::path& out_path
) {
    using namespace zhuo::win;
    const UpdateDialogLayout layout = ComputeUpdateDialogLayout(snap);
    const float pad = 16.0f;
    const int pw = static_cast<int>(std::ceil(layout.width + pad * 2.0f));
    const int ph = static_cast<int>(std::ceil(layout.height + pad * 2.0f));

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = pw;
    bmi.bmiHeader.biHeight = -ph;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    HBITMAP bmp = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f, 96.0f
    );
    ID2D1DCRenderTarget* rt = nullptr;
    if (mem && bmp && bits && SUCCEEDED(d2d->CreateDCRenderTarget(&props, &rt)) && rt) {
        HGDIOBJ old = SelectObject(mem, bmp);
        RECT brc{0, 0, pw, ph};
        rt->BindDC(mem, &brc);
        rt->BeginDraw();
        rt->Clear(D2D1::ColorF(0.11f, 0.13f, 0.17f, 1.0f));
        rt->SetTransform(D2D1::Matrix3x2F::Translation(pad, pad));
        CandidateWindow::DrawSoftShadow(rt, layout.width, layout.height, layout.corner_radius);
        UpdateDialogWindow::PaintIntoTarget(rt, dwrite, layout, snap, false, false, false, 0.0f, 0.35f);
        rt->SetTransform(D2D1::Matrix3x2F::Identity());
        rt->EndDraw();
        rt->Release();

        std::vector<uint8_t> png;
        const size_t nbytes = static_cast<size_t>(pw) * static_cast<size_t>(ph) * 4;
        std::vector<uint8_t> bgra(nbytes);
        std::memcpy(bgra.data(), bits, nbytes);
        for (size_t i = 3; i < nbytes; i += 4) bgra[i] = 255;
        if (EncodeBgraBufferToPng(bgra.data(), static_cast<uint32_t>(pw), static_cast<uint32_t>(ph), png)) {
            std::ofstream out(out_path, std::ios::binary | std::ios::trunc);
            out.write(reinterpret_cast<const char*>(png.data()), static_cast<std::streamsize>(png.size()));
        }
        SelectObject(mem, old);
    }
    if (bmp) DeleteObject(bmp);
    if (mem) DeleteDC(mem);
    if (screen) ReleaseDC(nullptr, screen);
}

} // namespace

int RunWin32PlatformTests(const std::string& dict_path, const std::string& dump_ui_dir) {
    using namespace zhuo::win;
    std::cout << "  [win32] Running Named Pipe, AppContainer SDDL, COM TIP & WIC PNG tests...\n";

    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

    // 1) AppContainer / LPAC SDDL creation
    SECURITY_ATTRIBUTES sa{};
    PSECURITY_DESCRIPTOR sd = nullptr;
    WIN_CHECK(CreateBrokerPipeSecurityAttributes(sa, sd));
    WIN_CHECK(sd != nullptr);
    if (sd) LocalFree(sd);

    // 2) Live Named Pipe server + TipBrokerClient transaction test
    const std::wstring test_pipe = L"\\\\.\\pipe\\ZhuoInputBrokerWin32Test_" + std::to_wstring(GetCurrentProcessId());
    const std::filesystem::path tmp_dir = std::filesystem::temp_directory_path() / "zhuo_win32_pipe_test";
    std::error_code ec;
    std::filesystem::remove_all(tmp_dir, ec);
    std::filesystem::create_directories(tmp_dir, ec);

    BrokerSessionManager mgr;
    WIN_CHECK(mgr.Initialize(dict_path, tmp_dir.string()));

    BrokerPipeServer server(&mgr, [](UiEffects) {});
    WIN_CHECK(server.Start(test_pipe));

    HANDLE pipe = INVALID_HANDLE_VALUE;
    for (int i = 0; i < 20; ++i) {
        if (WaitNamedPipeW(test_pipe.c_str(), 100)) {
            pipe = CreateFileW(test_pipe.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
            if (pipe != INVALID_HANDLE_VALUE) break;
        }
        Sleep(25);
    }
    WIN_CHECK(pipe != INVALID_HANDLE_VALUE);
    if (pipe != INVALID_HANDLE_VALUE) {
        DWORD mode = PIPE_READMODE_MESSAGE;
        SetNamedPipeHandleState(pipe, &mode, nullptr, nullptr);
        const auto req = EncodeOpenSessionRequest({GetCurrentProcessId(), 0, "notepad.exe"}, 1);
        std::vector<uint8_t> rep(4096);
        DWORD read_bytes = 0;
        WIN_CHECK(TransactNamedPipe(pipe, const_cast<uint8_t*>(req.data()), static_cast<DWORD>(req.size()), rep.data(), static_cast<DWORD>(rep.size()), &read_bytes, nullptr));
        rep.resize(read_bytes);
        OpenSessionReply orep{};
        WIN_CHECK(DecodeOpenSessionReply(rep.data(), rep.size(), orep));
        WIN_CHECK(orep.session_id != 0);
        CloseHandle(pipe);
    }

    server.Stop();
    mgr.Shutdown();
    std::filesystem::remove_all(tmp_dir, ec);

    // 3) Dynamic COM verification against zhuo_tip*.dll beside ZhuoWinTests.exe
    wchar_t exe_path[MAX_PATH * 2]{};
    const DWORD exe_len = GetModuleFileNameW(nullptr, exe_path, static_cast<DWORD>(sizeof(exe_path) / sizeof(exe_path[0])));
    if (exe_len > 0) {
        const std::filesystem::path exe_dir = std::filesystem::path(std::wstring(exe_path, exe_len)).parent_path();
#if defined(_M_ARM64) || defined(__aarch64__)
        const std::filesystem::path tip_path = exe_dir / L"zhuo_tip_arm64.dll";
#else
        const std::filesystem::path tip_path = exe_dir / L"zhuo_tip64.dll";
#endif
        HMODULE tip_mod = LoadLibraryW(tip_path.c_str());
        WIN_CHECK(tip_mod != nullptr);
        if (tip_mod) {
            using DllGetClassObjectFn = HRESULT(STDAPICALLTYPE*)(REFCLSID, REFIID, void**);
            using DllCanUnloadNowFn = HRESULT(STDAPICALLTYPE*)(void);
            auto get_cls = reinterpret_cast<DllGetClassObjectFn>(GetProcAddress(tip_mod, "DllGetClassObject"));
            auto can_unload = reinterpret_cast<DllCanUnloadNowFn>(GetProcAddress(tip_mod, "DllCanUnloadNow"));
            WIN_CHECK(get_cls != nullptr);
            WIN_CHECK(can_unload != nullptr);
            if (get_cls && can_unload) {
                WIN_CHECK(can_unload() == S_OK);
                IClassFactory* factory = nullptr;
                WIN_CHECK(SUCCEEDED(get_cls(CLSID_ZhuoTextService, IID_IClassFactory, reinterpret_cast<void**>(&factory))));
                WIN_CHECK(factory != nullptr);
                if (factory) {
                    WIN_CHECK(can_unload() == S_FALSE);
                    ITfTextInputProcessorEx* tip = nullptr;
                    WIN_CHECK(SUCCEEDED(factory->CreateInstance(nullptr, IID_ITfTextInputProcessorEx, reinterpret_cast<void**>(&tip))));
                    WIN_CHECK(tip != nullptr);
                    if (tip) {
                        auto check_qi = [tip](REFIID iid) {
                            IUnknown* unk = nullptr;
                            const HRESULT hr = tip->QueryInterface(iid, reinterpret_cast<void**>(&unk));
                            WIN_CHECK(SUCCEEDED(hr) && unk != nullptr);
                            if (unk) unk->Release();
                        };
                        check_qi(IID_ITfThreadMgrEventSink);
                        check_qi(IID_ITfKeyEventSink);
                        check_qi(IID_ITfCompositionSink);
                        check_qi(IID_ITfDisplayAttributeProvider);
                        check_qi(IID_ITfLangBarItemButton);
                        check_qi(IID_ITfSource);
                        check_qi(IID_ITfCompartmentEventSink);
                        tip->Release();
                    }
                    factory->Release();
                }
                WIN_CHECK(can_unload() == S_OK);
            }
            FreeLibrary(tip_mod);
        }
    }

    // 4) WIC offscreen PNG encoding
    std::vector<uint8_t> bgra(16 * 16 * 4, 0xFF);
    std::vector<uint8_t> png;
    WIN_CHECK(EncodeBgraBufferToPng(bgra.data(), 16, 16, png));
    WIN_CHECK(png.size() > 16);
    WIN_CHECK(png[0] == 0x89 && png[1] == 'P' && png[2] == 'N' && png[3] == 'G');

    // 5) BCrypt SHA-256 verification + stale .old sweep
    const std::filesystem::path upd_tmp = std::filesystem::temp_directory_path() / "zhuo_win32_upd_test";
    std::filesystem::remove_all(upd_tmp, ec);
    std::filesystem::create_directories(upd_tmp, ec);
    {
        std::ofstream f1(upd_tmp / "abc.bin", std::ios::binary);
        f1 << "abc";
        std::ofstream f2(upd_tmp / "zhuo_tip64.dll.123.old", std::ios::binary);
        f2 << "stale";
    }
    WIN_CHECK(ComputeFileSha256Hex(upd_tmp / "abc.bin") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    SweepStaleOldFiles(upd_tmp);
    WIN_CHECK(!std::filesystem::exists(upd_tmp / "zhuo_tip64.dll.123.old"));
    WIN_CHECK(std::filesystem::exists(upd_tmp / "abc.bin"));
    std::filesystem::remove_all(upd_tmp, ec);

    // 6) Win32 Direct2D UI components lifecycle (CandidateWindow, FloatingStatusBarWindow, StatusHudWindow, PreferencesWindow)
    {
        INITCOMMONCONTROLSEX icc{sizeof(icc), ICC_STANDARD_CLASSES | ICC_BAR_CLASSES | ICC_WIN95_CLASSES};
        InitCommonControlsEx(&icc);
        HINSTANCE hInst = GetModuleHandleW(nullptr);
        const std::filesystem::path ui_tmp = std::filesystem::temp_directory_path() / "zhuo_win32_ui_test";
        std::filesystem::remove_all(ui_tmp, ec);
        std::filesystem::create_directories(ui_tmp, ec);

        BrokerSessionManager ui_mgr;
        WIN_CHECK(ui_mgr.Initialize(dict_path, ui_tmp.string()));

        CandidateWindow cand_wnd;
        WIN_CHECK(cand_wnd.Create(hInst, CandidateWindow::Callbacks{}));

        std::vector<zhuo::win::StatusBarButtonId> status_bar_clicks;
        int status_bar_context_menus = 0;
        FloatingStatusBarWindow bar_wnd;
        WIN_CHECK(bar_wnd.Create(
            hInst,
            FloatingStatusBarWindow::Callbacks{
                [&status_bar_clicks](zhuo::win::StatusBarButtonId id) {
                    status_bar_clicks.push_back(id);
                },
                {},
                [&status_bar_context_menus](POINT) { ++status_bar_context_menus; }
            }
        ));

        StatusHudWindow hud_wnd;
        WIN_CHECK(hud_wnd.Create(hInst));

        PreferencesWindow prefs_wnd;
        WIN_CHECK(prefs_wnd.Create(hInst, &ui_mgr, PreferencesWindow::Callbacks{}));

        WinAppConfig cfg = ui_mgr.GetConfig();
        KeyResultPayload sample;
        sample.consumed = true;
        sample.preedit_text = "jintiantianqizhenbucuo";
        sample.preedit_caret_utf16 = 22;
        sample.candidates = {
            {"\xE4\xBB\x8A\xE5\xA4\xA9\xE5\xA4\xA9\xE6\xB0\x94\xE7\x9C\x9F\xE4\xB8\x8D\xE9\x94\x99", ""},
            {"\xE4\xBB\x8A\xE5\xA4\xA9\xE5\xA4\xA9\xE6\xB0\x94\xE7\x9C\x9F", ""},
            {"\xE4\xBB\x8A\xE5\xA4\xA9\xE5\xA4\xA9\xE6\xB0\x94", ""},
            {"\xE4\xBB\x8A\xE5\xA4\xA9", ""},
            {"\xE4\xBB\x8A", ""},
        };
        sample.highlighted_index = 0;
        sample.total_pages = 3;
        sample.has_next_page = true;

        CaretRectDto caret{300, 300, 302, 320, true};
        cand_wnd.ShowOrUpdate(sample, caret, cfg);
        WIN_CHECK(cand_wnd.IsVisible());

        ExpandedGridState grid;
        grid.active = true;
        grid.columns = 7;
        for (uint32_t i = 0; i < 25; ++i) {
            grid.all_candidates.push_back({i, i == 0 ? "\xE4\xBA\x8B\xE9\xA1\xB9" : "\xE6\x97\xB6", ""});
        }
        grid.highlighted_display_index = 7;
        cand_wnd.ShowOrUpdate(sample, grid, caret, cfg);
        WIN_CHECK(cand_wnd.IsVisible());

        StatusBarVisualState bar_st;
        bar_st.is_chinese = true;
        bar_st.screenshot_enabled = true;
        bar_st.show_update_pill = true;
        bar_st.update_label = "\xE2\x86\x91 \xE5\x8D\x87\xE7\xBA\xA7 v0.3.0";
        bar_wnd.ShowOrUpdate(bar_st, cfg);
        WIN_CHECK(bar_wnd.IsVisible());
        {
            const auto bar_layout = bar_wnd.ComputeDWriteLayout(bar_st);
            const UINT bar_dpi = GetDpiForWindow(bar_wnd.Hwnd());
            const float bar_scale = bar_dpi > 0 ? (static_cast<float>(bar_dpi) / 96.0f) : 1.0f;
            auto click_bar_button = [&](zhuo::win::StatusBarButtonId id) {
                for (const auto& btn : bar_layout.buttons) {
                    if (btn.id != id) continue;
                    const LPARAM pt = MAKELPARAM(
                        static_cast<int>(std::lround((btn.rect.x + btn.rect.width * 0.5f + 7.0f) * bar_scale)),
                        static_cast<int>(std::lround((btn.rect.y + btn.rect.height * 0.5f + 5.0f) * bar_scale))
                    );
                    SendMessageW(bar_wnd.Hwnd(), WM_LBUTTONDOWN, MK_LBUTTON, pt);
                    SendMessageW(bar_wnd.Hwnd(), WM_LBUTTONUP, 0, pt);
                    return true;
                }
                return false;
            };
            WIN_CHECK(click_bar_button(zhuo::win::StatusBarButtonId::Screenshot));
            WIN_CHECK(click_bar_button(zhuo::win::StatusBarButtonId::Preferences));
            WIN_CHECK(click_bar_button(zhuo::win::StatusBarButtonId::BrandGrip));
            WIN_CHECK(status_bar_clicks.size() == 2);
            if (status_bar_clicks.size() == 2) {
                WIN_CHECK(status_bar_clicks[0] == zhuo::win::StatusBarButtonId::Screenshot);
                WIN_CHECK(status_bar_clicks[1] == zhuo::win::StatusBarButtonId::Preferences);
            }
            WIN_CHECK(status_bar_context_menus == 1);
        }
        hud_wnd.ShowBadge("\xE4\xB8\xAD", caret, 200);

        ScreenshotOverlay shot_overlay;
        WIN_CHECK(shot_overlay.Initialize(hInst, prefs_wnd.Hwnd(), ScreenshotOverlay::Callbacks{}));
        WinAppConfig shot_cfg = cfg;
        shot_cfg.screenshot_vk = VK_F12;
        shot_cfg.screenshot_modifiers = ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT | ZHUO_HOTKEY_MOD_SHIFT;
        shot_overlay.ApplyHotkeyConfig(shot_cfg);
        WIN_CHECK(!shot_overlay.IsCapturing());
        WIN_CHECK(!shot_overlay.EffectiveHotkeyString().empty());
        shot_overlay.Shutdown();

        int dlg_upgrade_clicks = 0;
        int dlg_dismiss_clicks = 0;
        UpdateDialogWindow upd_dlg;
        WIN_CHECK(upd_dlg.Create(
            hInst,
            UpdateDialogWindow::Callbacks{
                [&]() { ++dlg_upgrade_clicks; },
                []() {},
                [&]() { ++dlg_dismiss_clicks; }
            }
        ));
        UpdateStateSnapshot dlg_sample;
        dlg_sample.current_version = "0.2.1";
        dlg_sample.target_version = "0.2.2";
        dlg_sample.total_bytes = 27093354ULL;
        dlg_sample.notes =
            "1\xE3\x80\x81\xE5\x85\xA8\xE6\x96\xB0\xE6\x94\xAF\xE6\x8C\x81\xE7\xBA\xAF\xE5\xA3\xB0\xE6\xAF\x8D\xE7\xAE\x80\xE6\x8B\xBC\xE5\xA4\x9A\xE8\xAF\x8D\xE7\xBB\x84\xE5\x8F\xA5\xE4\xB8\x8E\xE7\xBF\x98\xE8\x88\x8C\xE5\xA3\xB0\xE6\xAF\x8D\xE8\xBF\x87\xE6\xBB\xA4\n"
            "2\xE3\x80\x81\xE4\xBC\x98\xE5\x8C\x96\xE5\x80\x99\xE9\x80\x89\xE6\xA1\x86\xE5\x85\x89\xE6\xA0\x87\xE8\xB7\x9F\xE9\x9A\x8F\xE4\xB8\x8E DWM \xE6\x97\xA0\xE9\x97\xAA\xE7\x83\x81\xE6\xB8\xB2\xE6\x9F\x93\n"
            "3\xE3\x80\x81\xE5\x8D\x87\xE7\xBA\xA7\xE7\xBB\x84\xE4\xBB\xB6\xE6\x94\xAF\xE6\x8C\x81\xE5\x8D\x87\xE7\xBA\xA7\xE5\xBC\xB9\xE6\xA1\x86\xE4\xB8\x8E\xE4\xB8\x8B\xE8\xBD\xBD\xE8\xBF\x9B\xE5\xBA\xA6\xE5\xB1\x95\xE7\xA4\xBA";
        dlg_sample.stage = UpdateStage::Available;
        upd_dlg.Show(dlg_sample, false);
        WIN_CHECK(upd_dlg.IsVisible());
        {
            const auto dl = ComputeUpdateDialogLayout(dlg_sample);
            const UINT ddpi = GetDpiForWindow(upd_dlg.Hwnd());
            const float dscale = ddpi > 0 ? (static_cast<float>(ddpi) / 96.0f) : 1.0f;
            const LPARAM p_pri = MAKELPARAM(
                static_cast<int>(std::lround((dl.primary_btn_rect.x + dl.primary_btn_rect.width * 0.5f + 12.0f) * dscale)),
                static_cast<int>(std::lround((dl.primary_btn_rect.y + dl.primary_btn_rect.height * 0.5f + 12.0f) * dscale))
            );
            SendMessageW(upd_dlg.Hwnd(), WM_LBUTTONDOWN, MK_LBUTTON, p_pri);
            SendMessageW(upd_dlg.Hwnd(), WM_LBUTTONUP, 0, p_pri);
            WIN_CHECK(dlg_upgrade_clicks == 1);

            dlg_sample.stage = UpdateStage::Downloading;
            dlg_sample.progress_pct = 22;
            upd_dlg.UpdateSnapshot(dlg_sample);
            WIN_CHECK(upd_dlg.IsVisible());

            const LPARAM p_close = MAKELPARAM(
                static_cast<int>(std::lround((dl.close_btn_rect.x + dl.close_btn_rect.width * 0.5f + 12.0f) * dscale)),
                static_cast<int>(std::lround((dl.close_btn_rect.y + dl.close_btn_rect.height * 0.5f + 12.0f) * dscale))
            );
            SendMessageW(upd_dlg.Hwnd(), WM_LBUTTONDOWN, MK_LBUTTON, p_close);
            SendMessageW(upd_dlg.Hwnd(), WM_LBUTTONUP, 0, p_close);
            WIN_CHECK(!upd_dlg.IsVisible());
            WIN_CHECK(dlg_dismiss_clicks == 1);
        }

        if (!dump_ui_dir.empty()) {
            const std::filesystem::path dump_dir(dump_ui_dir);
            std::filesystem::create_directories(dump_dir, ec);
            ID2D1Factory* d2d = nullptr;
            IDWriteFactory* dwrite = nullptr;
            D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &d2d);
            DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown**>(&dwrite));
            if (d2d && dwrite) {
                DumpD2DCandidateSample(d2d, dwrite, sample, ExpandedGridState{}, CandidateThemePref::SystemVibrancy, CandidateOrientationPref::Horizontal, false, dump_dir / "cand_glass.png");
                DumpD2DCandidateSample(d2d, dwrite, sample, ExpandedGridState{}, CandidateThemePref::SogouBlue, CandidateOrientationPref::Horizontal, false, dump_dir / "cand_blue.png");
                DumpD2DCandidateSample(d2d, dwrite, sample, ExpandedGridState{}, CandidateThemePref::InkDark, CandidateOrientationPref::Horizontal, true, dump_dir / "cand_dark.png");
                DumpD2DCandidateSample(d2d, dwrite, sample, ExpandedGridState{}, CandidateThemePref::WarmPaper, CandidateOrientationPref::Horizontal, false, dump_dir / "cand_paper.png");
                DumpD2DCandidateSample(d2d, dwrite, sample, grid, CandidateThemePref::SystemVibrancy, CandidateOrientationPref::Horizontal, false, dump_dir / "cand_expanded.png");
                DumpD2DStatusBarSample(d2d, bar_wnd, bar_st, CandidateThemePref::SystemVibrancy, false, dump_dir / "status_bar_light.png");
                DumpD2DStatusBarSample(d2d, bar_wnd, bar_st, CandidateThemePref::InkDark, true, dump_dir / "status_bar_dark.png");
                UpdateStateSnapshot dlg_dl = dlg_sample;
                dlg_dl.stage = UpdateStage::Downloading;
                dlg_dl.progress_pct = 22;
                DumpD2DUpdateDialogSample(d2d, dwrite, dlg_dl, dump_dir / "update_dialog_downloading.png");
                UpdateStateSnapshot dlg_av = dlg_sample;
                dlg_av.stage = UpdateStage::Available;
                DumpD2DUpdateDialogSample(d2d, dwrite, dlg_av, dump_dir / "update_dialog_available.png");
            }
            if (dwrite) dwrite->Release();
            if (d2d) d2d->Release();

            prefs_wnd.Show(PrefTab::General);
            MSG msg{};
            for (int i = 0; i < 30; ++i) {
                while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
                Sleep(10);
            }
            CaptureHwndToPng(prefs_wnd.Hwnd(), dump_dir / "prefs_general.png");
            prefs_wnd.Show(PrefTab::Phrases);
            for (int i = 0; i < 30; ++i) {
                while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
                Sleep(10);
            }
            CaptureHwndToPng(prefs_wnd.Hwnd(), dump_dir / "prefs_phrases.png");
            prefs_wnd.Show(PrefTab::Lexicon);
            for (int i = 0; i < 30; ++i) {
                while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
                Sleep(10);
            }
            CaptureHwndToPng(prefs_wnd.Hwnd(), dump_dir / "prefs_lexicon.png");
            prefs_wnd.Show(PrefTab::Appearance);
            for (int i = 0; i < 30; ++i) {
                while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
                Sleep(10);
            }
            CaptureHwndToPng(prefs_wnd.Hwnd(), dump_dir / "prefs_appearance.png");
            prefs_wnd.Show(PrefTab::Screenshot);
            for (int i = 0; i < 30; ++i) {
                while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                    TranslateMessage(&msg);
                    DispatchMessageW(&msg);
                }
                Sleep(10);
            }
            CaptureHwndToPng(prefs_wnd.Hwnd(), dump_dir / "prefs_screenshot.png");
        }

        upd_dlg.Destroy();
        prefs_wnd.Destroy();
        hud_wnd.Destroy();
        bar_wnd.Destroy();
        cand_wnd.Destroy();
        ui_mgr.Shutdown();
        std::filesystem::remove_all(ui_tmp, ec);
    }

    CoUninitialize();
    return g_win32_failures;
}
